// dial.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-11-27
//
// Purpose: one SSH connection along a route (Docs/design/02-CONNECTIONS.md §2): each hop reached
// over the one before it (a direct-tcpip channel, as ProxyJump does), the first over TCP or a
// ProxyCommand, each host key checked and each login made (auth.go); and keepalives, so a
// connection that died is noticed and its terminals are told.
//
// Notes:
// - A connection's handshake stops when its context ends: the context closes the connection under
//   it (context.AfterFunc), since x/crypto's handshake takes no context.
// - Keepalives: every AliveInterval (ServerAliveInterval; 15 seconds by default — OpenSSH sends
//   none by default, but a terminal must notice a dead connection to say so), and the connection
//   is closed after aliveMisses unanswered, as OpenSSH's ServerAliveCountMax.
// - A connection is marked ended the moment a read from under it fails (watchedConn) — before x/crypto
//   tells its channels — so a terminal that saw its shell's channel end never gets the dead
//   connection again from the pool.
// - The agent of the last hop is kept for forwarding (shell.go), with this device's key beside it
//   (forward.go); every agent connection made while logging in is closed with the connection.
// - Each hop's steps are traced (trace.go): reaching it and how long that took, its key, its
//   banner, and how it was logged in to.
// - A first hop reached over TCP that answers "no route to host" at once is tried again, a few
//   times over about four seconds (dialAgain): on macOS 15 and later, an app allowed on the local
//   network is still refused its first connection to it after an update, until the system has
//   learned the new build's executable (nehelper: "Local network allowed by preference … but
//   received prompt"), some 30 ms later; every pane on a LAN host failed "no route to host" at the
//   first launch of a new build (2026-10-27). The network's own answer — no host on the link —
//   comes only after the ARP wait, seconds later, and is not tried again. A later hop is reached
//   by the hop before it, where no such rule holds.

package sshc

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"strings"
	"sync"
	"syscall"
	"time"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"
)

const (
	defaultConnectTimeout = 15 * time.Second
	defaultAliveInterval  = 15 * time.Second
	aliveMisses           = 3
)

var (
	// noRouteWaits are the waits before each new try after a "no route to host" that came at once
	// (dialAgain); a variable, so tests wait less.
	noRouteWaits = []time.Duration{250 * time.Millisecond, 500 * time.Millisecond, time.Second, 2 * time.Second}
	// atOnce is how soon a "no route to host" comes when the system refused the connection rather
	// than the network finding no host: the network's comes after the ARP wait.
	atOnce = time.Second
)

// Dialer makes connections.
type Dialer struct {
	KnownHosts *KnownHosts
	Keys       Keys
	// ClientVersion is the SSH version string ("SSH-2.0-sdTerm_1.0"); empty: x/crypto's.
	ClientVersion string
}

// Client is a connection to the last hop of a route, through the others.
type Client struct {
	*ssh.Client
	// Hop is the last hop; Login how it was logged in to.
	Hop   Hop
	Login *Login
	// forwarding is the agent forwarded to the last hop when a shell asks for it (forward.go): the
	// agent its login used and this device's key; nil: nothing to forward.
	forwarding *forwardedAgent

	// mu guards chain and closers: a connection under them can end while Dial still adds to them.
	mu        sync.Mutex
	chain     []*ssh.Client
	closers   []io.Closer
	done      chan struct{}
	closeOnce sync.Once
	forward   sync.Once
	forwardOK error
}

// Dial connects along hops, asking p what it needs.
func (d *Dialer) Dial(ctx context.Context, hops []Hop, p Prompter) (*Client, error) {
	return d.dial(ctx, hops, p, nil)
}

// dial connects along hops; the last logs in with only listing when it is given (listing.go).
func (d *Dialer) dial(ctx context.Context, hops []Hop, p Prompter, listing ssh.Signer) (*Client, error) {
	if len(hops) == 0 {
		return nil, errors.New("no host to connect to")
	}
	c := &Client{done: make(chan struct{})}
	fail := func(err error) (*Client, error) {
		c.closeAll()
		return nil, err
	}
	for i, hop := range hops {
		var conn net.Conn
		var err error
		via := ""
		switch {
		case i > 0:
			via = " through " + hops[i-1].Label()
		case hop.ProxyCommand != "":
			via = " with its ProxyCommand"
		}
		trace(p, StageReaching, "Connecting to %s (%s)%s", hop.Label(), hop.Address(), via)
		began := time.Now()
		switch {
		case i > 0:
			conn, err = c.Client.DialContext(ctx, "tcp", hop.Address())
		case hop.ProxyCommand != "":
			conn, err = proxyCommand(ctx, hop.ProxyCommand)
		default:
			timeout := hop.ConnectTimeout
			if timeout == 0 {
				timeout = defaultConnectTimeout
			}
			conn, err = dialAgain(ctx, p, hop.Address(), func(ctx context.Context) (net.Conn, error) {
				return (&net.Dialer{Timeout: timeout}).DialContext(ctx, "tcp", hop.Address())
			})
		}
		if err != nil {
			return fail(fmt.Errorf("%s: %w", hop.Label(), err))
		}
		trace(p, StageReaching, "Reached %s in %s", hop.Address(), millis(time.Since(began)))
		conn = &watchedConn{Conn: conn, ended: c.Close}
		login := &Login{}
		var methods []ssh.AuthMethod
		var ag agent.ExtendedAgent
		var agentConn io.Closer
		if listing != nil && i == len(hops)-1 {
			methods = []ssh.AuthMethod{ssh.PublicKeys(listing)}
		} else {
			methods, ag, agentConn = authMethods(ctx, hop, d.Keys, p, login)
		}
		if agentConn != nil {
			c.mu.Lock()
			c.closers = append(c.closers, agentConn)
			c.mu.Unlock()
		}
		config := &ssh.ClientConfig{User: hop.User, Auth: methods, ClientVersion: d.ClientVersion,
			HostKeyCallback:   d.KnownHosts.callback(ctx, hop, p),
			HostKeyAlgorithms: d.KnownHosts.algorithms(hop),
			BannerCallback: func(message string) error {
				trace(p, StageLogin, "%s says: %s", hop.Label(), strings.TrimSpace(message))
				return nil
			}}
		stop := context.AfterFunc(ctx, func() { conn.Close() })
		sc, chans, reqs, err := ssh.NewClientConn(conn, hop.Address(), config)
		stop()
		if err != nil {
			conn.Close()
			if ctx.Err() != nil {
				return fail(ctx.Err())
			}
			if stopped := login.stoppedBy(); stopped != nil {
				err = stopped // a key the host took could not sign (auth.go)
			}
			// The device key is offered on every hop but a listing login's last (authMethods).
			offered := d.Keys.Device != nil && !(listing != nil && i == len(hops)-1)
			return fail(loginError(hop, err, offered && !login.UsedDeviceKey()))
		}
		trace(p, StageLogin, "Logged in to %s %s", hop.Label(), login.how())
		client := ssh.NewClient(sc, chans, reqs)
		c.mu.Lock()
		c.chain = append(c.chain, client)
		c.mu.Unlock()
		c.Client, c.Hop, c.Login = client, hop, login
		if i == len(hops)-1 && listing == nil {
			c.forwarding = newForwardedAgent(c.lifetime(), ag, d.Keys.Device, hop.Label(), p)
		}
	}
	go func() {
		_ = c.Client.Wait()
		c.Close()
	}()
	go c.keepAlive()
	return c, nil
}

// watchedConn ends its connection when a read from it fails.
type watchedConn struct {
	net.Conn
	ended func()
	once  sync.Once
}

func (w *watchedConn) Read(b []byte) (int, error) {
	n, err := w.Conn.Read(b)
	if err != nil {
		w.once.Do(w.ended)
	}
	return n, err
}

// loginError says what went wrong in words the user can act on, keeping x/crypto's.
// LoginRefusedError is a host that took none of the ways this device offered to log in.
type LoginRefusedError struct {
	Hop Hop
	Err error
	// DeviceKey: this device's key was offered and not taken — the host does not hold it, and the
	// app says how it gets there (06-SYNC.md §1).
	DeviceKey bool
}

func (e *LoginRefusedError) Error() string {
	return fmt.Sprintf("%s did not let this device log in (%v)", e.Hop.Label(), e.Err)
}

func (e *LoginRefusedError) Unwrap() error { return e.Err }

// deviceRefused says this device's key was offered to the hop and not taken.
func loginError(hop Hop, err error, deviceRefused bool) error {
	var changed *HostKeyChangedError
	switch {
	case errors.Is(err, ErrCancelled), errors.Is(err, ErrNotInFront), errors.As(err, &changed):
		return err
	case strings.Contains(err.Error(), "unable to authenticate"):
		return &LoginRefusedError{Hop: hop, Err: err, DeviceKey: deviceRefused}
	}
	return fmt.Errorf("%s: %w", hop.Label(), err)
}

// Done is closed when the connection has ended.
func (c *Client) Done() <-chan struct{} { return c.done }

// ended says whether the connection has ended.
func (c *Client) ended() bool {
	select {
	case <-c.done:
		return true
	default:
		return false
	}
}

// Close ends the connection and every hop under it.
func (c *Client) Close() {
	c.closeOnce.Do(func() {
		c.closeAll()
		close(c.done)
	})
}

func (c *Client) closeAll() {
	c.mu.Lock()
	defer c.mu.Unlock()
	for i := len(c.chain) - 1; i >= 0; i-- {
		c.chain[i].Close()
	}
	for _, cl := range c.closers {
		cl.Close()
	}
}

// keepAlive closes the connection when the host stops answering.
func (c *Client) keepAlive() {
	interval := c.Hop.AliveInterval
	if interval == 0 {
		interval = defaultAliveInterval
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	misses := 0
	for {
		select {
		case <-c.done:
			return
		case <-ticker.C:
		}
		answered := make(chan error, 1)
		go func() {
			_, _, err := c.SendRequest("keepalive@openssh.com", true, nil)
			answered <- err
		}()
		select {
		case <-c.done:
			return
		case err := <-answered:
			if err != nil {
				c.Close()
				return
			}
			misses = 0
		case <-time.After(interval):
			misses++
			if misses >= aliveMisses {
				c.Close()
				return
			}
		}
	}
}

// Check closes the connection unless the host answers a keepalive within timeout.
func (c *Client) Check(timeout time.Duration) {
	answered := make(chan error, 1)
	go func() {
		_, _, err := c.SendRequest("keepalive@openssh.com", true, nil)
		answered <- err
	}()
	select {
	case err := <-answered:
		if err != nil {
			c.Close()
		}
	case <-time.After(timeout):
		c.Close()
	case <-c.done:
	}
}

// forwardAgent serves the agent's channels the host opens, once per connection.
func (c *Client) forwardAgent() error {
	c.forward.Do(func() {
		if c.forwarding == nil {
			c.forwardOK = errors.New("no agent to forward")
			return
		}
		c.forwardOK = agent.ForwardToAgent(c.Client, c.forwarding)
	})
	return c.forwardOK
}

// ForwardAgentTo forwards the connection's agent (forward.go) to the program session runs: the host
// gives it SSH_AUTH_SOCK. An error when there is nothing to forward, or the host refused.
func (c *Client) ForwardAgentTo(session *ssh.Session) error {
	if err := c.forwardAgent(); err != nil {
		return err
	}
	return agent.RequestAgentForwarding(session)
}

// lifetime is a context that ends when the connection does: a question a forwarded agent asked
// is withdrawn then.
func (c *Client) lifetime() context.Context {
	ctx, cancel := context.WithCancel(context.Background())
	go func() {
		<-c.done
		cancel()
	}()
	return ctx
}

// dialAgain dials with dial, and again after each of noRouteWaits while the answer is a "no route
// to host" that came at once (see the file's notes): the system refusing this app the local network
// until it knows a new build. Any other answer, or one that took longer, is final.
func dialAgain(ctx context.Context, p Prompter, address string, dial func(context.Context) (net.Conn, error)) (net.Conn, error) {
	for attempt := 0; ; attempt++ {
		began := time.Now()
		conn, err := dial(ctx)
		if err == nil || attempt == len(noRouteWaits) || !errors.Is(err, syscall.EHOSTUNREACH) ||
			time.Since(began) > atOnce {
			return conn, err
		}
		wait := noRouteWaits[attempt]
		trace(p, StageReaching, "No route to %s yet; the system may still be letting this app onto the "+
			"local network. Trying again in %s", address, millis(wait))
		select {
		case <-ctx.Done():
			return nil, err
		case <-time.After(wait):
		}
	}
}
