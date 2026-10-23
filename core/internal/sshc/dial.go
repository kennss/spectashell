// dial.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: one SSH connection along a route (Docs/DESIGN.md §5.2): each hop reached over the one
// before it (a direct-tcpip channel, as ProxyJump does), the first over TCP or a ProxyCommand, each
// host key checked and each login made (auth.go); and keepalives, so a connection that died is
// noticed and its terminals are told.
//
// Notes:
// - A connection's handshake stops when its context ends: the context closes the connection under
//   it (context.AfterFunc), since x/crypto's handshake takes no context.
// - Keepalives: every AliveInterval (ServerAliveInterval; 15 seconds by default — OpenSSH sends
//   none by default, but a terminal must notice a dead connection to say so), and the connection
//   is closed after aliveMisses unanswered, as OpenSSH's ServerAliveCountMax.
// - The agent of the last hop is kept for forwarding (shell.go); every agent connection made
//   while logging in is closed with the connection.

package sshc

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"
)

const (
	defaultConnectTimeout = 15 * time.Second
	defaultAliveInterval  = 15 * time.Second
	aliveMisses           = 3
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
	// Agent is the agent the last hop's login used, for forwarding; nil: none.
	Agent agent.ExtendedAgent

	chain     []*ssh.Client
	closers   []io.Closer
	done      chan struct{}
	closeOnce sync.Once
	forward   sync.Once
	forwardOK error
}

// Dial connects along hops, asking p what it needs.
func (d *Dialer) Dial(ctx context.Context, hops []Hop, p Prompter) (*Client, error) {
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
		switch {
		case i > 0:
			conn, err = c.chain[i-1].DialContext(ctx, "tcp", hop.Address())
		case hop.ProxyCommand != "":
			conn, err = proxyCommand(ctx, hop.ProxyCommand)
		default:
			timeout := hop.ConnectTimeout
			if timeout == 0 {
				timeout = defaultConnectTimeout
			}
			conn, err = (&net.Dialer{Timeout: timeout}).DialContext(ctx, "tcp", hop.Address())
		}
		if err != nil {
			return fail(fmt.Errorf("%s: %w", hop.Label(), err))
		}
		login := &Login{}
		methods, ag, agentConn := authMethods(ctx, hop, d.Keys, p, login)
		if agentConn != nil {
			c.closers = append(c.closers, agentConn)
		}
		config := &ssh.ClientConfig{User: hop.User, Auth: methods, ClientVersion: d.ClientVersion,
			HostKeyCallback:   d.KnownHosts.callback(ctx, hop, p),
			HostKeyAlgorithms: d.KnownHosts.algorithms(hop)}
		stop := context.AfterFunc(ctx, func() { conn.Close() })
		sc, chans, reqs, err := ssh.NewClientConn(conn, hop.Address(), config)
		stop()
		if err != nil {
			conn.Close()
			if ctx.Err() != nil {
				return fail(ctx.Err())
			}
			return fail(loginError(hop, err))
		}
		client := ssh.NewClient(sc, chans, reqs)
		c.chain = append(c.chain, client)
		c.Client, c.Hop, c.Login, c.Agent = client, hop, login, ag
	}
	go func() {
		_ = c.Client.Wait()
		c.Close()
	}()
	go c.keepAlive()
	return c, nil
}

// loginError says what went wrong in words the user can act on, keeping x/crypto's.
func loginError(hop Hop, err error) error {
	var changed *HostKeyChangedError
	switch {
	case errors.Is(err, ErrCancelled), errors.As(err, &changed):
		return err
	case strings.Contains(err.Error(), "unable to authenticate"):
		return fmt.Errorf("%s did not let this device log in (%v)", hop.Label(), err)
	}
	return fmt.Errorf("%s: %w", hop.Label(), err)
}

// Done is closed when the connection has ended.
func (c *Client) Done() <-chan struct{} { return c.done }

// Close ends the connection and every hop under it.
func (c *Client) Close() {
	c.closeOnce.Do(func() {
		c.closeAll()
		close(c.done)
	})
}

func (c *Client) closeAll() {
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

// forwardAgent serves the agent's channels the host opens, once per connection.
func (c *Client) forwardAgent() error {
	c.forward.Do(func() {
		if c.Agent == nil {
			c.forwardOK = errors.New("no agent to forward")
			return
		}
		c.forwardOK = agent.ForwardToAgent(c.Client, c.Agent)
	})
	return c.forwardOK
}
