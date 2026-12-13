// forwards.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: Port Forwarding (Docs/design/02-CONNECTIONS.md §5, design ROUND3.md §5): a port of a
// host opened on this device — connections to 127.0.0.1:<local> here go, over the host's SSH
// connection, to localhost:<remote> there (ssh -L), for a web app on a GPU box (ComfyUI's 8188,
// TensorBoard's 6006) to open in this device's browser.
//
// Notes:
//   - Only 127.0.0.1 is listened on: the port is the user's, never offered to the network.
//   - The connection is the pool's, shared with the host's terminals (one login), and held while
//     the forward runs so it is not let go between connections. Each connection through the
//     forward asks the pool for the client again, quietly: after the network dropped it comes from
//     a new connection, and one that needs the user fails that connection rather than ask.
//   - A local port of 0 takes the remote port's number, or the first of the next maxTries that is
//     free ("6006 was in use here"); a port the user named is that one or none.
//   - A remote port outside 1–65535, or a local one above it, is refused before connecting: port 0
//     there is no port, and here it made listen open one the system chose while the app was told
//     port 0 (a page of port 0 beside a shell, 2026-11-01).
//   - A connection the host refuses (nothing listens there) is said in Forward.error while the
//     forward runs; the next one made clears it.

//go:build unix

package bus

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"strconv"
	"sync"
	"syscall"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshc"
)

// maxTries is how many ports after the remote one are tried when it is in use here.
const maxTries = 20

// forward is one running forward.
type forward struct {
	cancel   context.CancelFunc
	listener net.Listener
	// errMu guards lastErr, what Forward.error last said while running.
	errMu   sync.Mutex
	lastErr string
}

func (c *Core) onStartForward(s *cpb.StartForward) {
	id := s.GetForwardId()
	state := func(st cpb.Forward_State, port int, err string) {
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Forward{Forward: &cpb.Forward{ForwardId: id, State: st,
			LocalPort: uint32(port), Error: err}}})
	}
	c.mu.Lock()
	start := c.start
	_, running := c.forwards[id]
	ctx, cancel := context.WithCancel(c.ctx)
	if !running {
		c.forwards[id] = &forward{cancel: cancel}
	}
	c.mu.Unlock()
	if running {
		cancel()
		return // already started: StartForward again is not a second one
	}
	fail := func(err error) {
		cancel()
		c.mu.Lock()
		delete(c.forwards, id)
		c.mu.Unlock()
		state(cpb.Forward_STATE_FAILED, 0, err.Error())
	}
	if start == nil {
		fail(errors.New("the core was not started"))
		return
	}
	if err := checkPorts(int(s.GetLocalPort()), int(s.GetRemotePort())); err != nil {
		fail(err)
		return
	}
	state(cpb.Forward_STATE_STARTING, 0, "")
	d := s.GetDestination()
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump()}, c.routeEnv(start))
	if err != nil {
		fail(err)
		return
	}
	key := sshc.RouteKey(hops)
	dialer := c.dialer(start)
	asker := &asker{c: c}
	_, hold, err := c.pool.Get(ctx, key, func(ctx context.Context) (*sshc.Client, error) {
		return dialer.Dial(ctx, hops, asker)
	})
	if err != nil {
		fail(errors.New(openFailure(err)))
		return
	}
	listener, port, err := listen(int(s.GetLocalPort()), int(s.GetRemotePort()))
	if err != nil {
		hold()
		fail(err)
		return
	}
	c.mu.Lock()
	f := c.forwards[id]
	if f == nil || ctx.Err() != nil { // stopped while it started
		c.mu.Unlock()
		listener.Close()
		hold()
		return
	}
	f.listener = listener
	c.mu.Unlock()
	state(cpb.Forward_STATE_RUNNING, port, "")
	remote := net.JoinHostPort("localhost", strconv.Itoa(int(s.GetRemotePort())))
	go func() {
		defer hold()
		for {
			conn, err := listener.Accept()
			if err != nil {
				if ctx.Err() == nil { // the port closed under it, not stopped
					c.mu.Lock()
					delete(c.forwards, id)
					c.mu.Unlock()
					cancel()
					state(cpb.Forward_STATE_FAILED, port, "the port here closed: "+err.Error())
				}
				return
			}
			go c.carry(ctx, f, id, port, conn, key, dialer, hops, remote)
		}
	}()
}

// carry joins one connection here to the remote port, over the host's connection.
func (c *Core) carry(ctx context.Context, f *forward, id uint64, port int, local net.Conn, key string,
	dialer *sshc.Dialer, hops []sshc.Hop, remote string) {
	defer local.Close()
	client, release, err := c.pool.Get(ctx, key, func(ctx context.Context) (*sshc.Client, error) {
		return dialer.Dial(ctx, hops, silent{})
	})
	if err != nil {
		c.forwardProblem(f, id, port, "could not reach the host: "+openFailure(err))
		return
	}
	defer release()
	there, err := client.Dial("tcp", remote)
	if err != nil {
		c.forwardProblem(f, id, port, fmt.Sprintf("nothing on the host took the connection to port %s",
			remote[len("localhost:"):]))
		return
	}
	defer there.Close()
	c.forwardProblem(f, id, port, "")
	done := make(chan struct{}, 2)
	go func() { io.Copy(there, local); done <- struct{}{} }()
	go func() { io.Copy(local, there); done <- struct{}{} }()
	select {
	case <-done:
	case <-ctx.Done():
	}
}

// forwardProblem tells the app what a running forward's last connection met, when it changed.
func (c *Core) forwardProblem(f *forward, id uint64, port int, problem string) {
	f.errMu.Lock()
	changed := f.lastErr != problem
	f.lastErr = problem
	f.errMu.Unlock()
	if changed {
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Forward{Forward: &cpb.Forward{ForwardId: id,
			State: cpb.Forward_STATE_RUNNING, LocalPort: uint32(port), Error: problem}}})
	}
}

func (c *Core) onStopForward(s *cpb.StopForward) {
	id := s.GetForwardId()
	c.mu.Lock()
	f := c.forwards[id]
	delete(c.forwards, id)
	c.mu.Unlock()
	if f == nil {
		return
	}
	f.cancel()
	if f.listener != nil {
		f.listener.Close()
	}
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Forward{Forward: &cpb.Forward{ForwardId: id,
		State: cpb.Forward_STATE_STOPPED}}})
}

// stopForwards closes every forward (the core stops).
func (c *Core) stopForwards() {
	c.mu.Lock()
	forwards := c.forwards
	c.forwards = map[uint64]*forward{}
	c.mu.Unlock()
	for _, f := range forwards {
		f.cancel()
		if f.listener != nil {
			f.listener.Close()
		}
	}
}

// listen opens 127.0.0.1:local, or with local 0 the remote port's number or the first free one of
// the next maxTries.
// checkPorts refuses a remote port that is none (0, or above 65535) and a local one above 65535;
// a local 0 asks for the remote number or the next free one.
func checkPorts(local, remote int) error {
	if remote < 1 || remote > 65535 {
		return fmt.Errorf("port %d is no port of the host", remote)
	}
	if local < 0 || local > 65535 {
		return fmt.Errorf("port %d is no port here", local)
	}
	return nil
}

func listen(local, remote int) (net.Listener, int, error) {
	if local != 0 {
		l, err := net.Listen("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(local)))
		if err != nil {
			return nil, 0, fmt.Errorf("port %d cannot be opened here: %w", local, err)
		}
		return l, local, nil
	}
	for port := remote; port <= remote+maxTries && port <= 65535; port++ {
		l, err := net.Listen("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(port)))
		if err == nil {
			return l, port, nil
		}
		if !errors.Is(err, syscall.EADDRINUSE) {
			return nil, 0, fmt.Errorf("port %d cannot be opened here: %w", port, err)
		}
	}
	return nil, 0, fmt.Errorf("ports %d to %d are all in use here", remote, min(remote+maxTries, 65535))
}
