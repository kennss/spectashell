// telnet.go
// Author: Kennt Kim
// Created: 2026-10-29 · Last updated: 2026-12-13
//
// Purpose: consoles' own requests (Docs/design/02-CONNECTIONS.md §6): a telnet session the app
// connects itself (OpenTelnet), on an iPad or iPhone with no host to go through — the engine's
// telnet link, attached as a plain SSH shell is — and a host's serial ports, for the host editor
// (ListSerialPorts). Telnet on the Mac, and through a host, is a console a keeper runs instead
// (spectashell-keeper telnet, opened with OpenLocal or OpenHost), so it outlives the app.
//
// Notes:
//   - Its connecting is told as a host's is (ConnectProgress, then OpenFailed with why), and Close
//     while it connects stops it, as for a host (cancelConnect).
//   - Nothing keeps it: the server closing the session is the program's exit; a connection that
//     drops loses the terminal, and the pane offers Reconnect.

//go:build unix

package bus

import (
	"context"
	"fmt"
	"net"
	"strconv"
	"time"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/telnet"
	"github.com/kennss/spectashell-keeper/termhost"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/keeperssh"
	"github.com/kennss/spectashell/core/internal/sshc"
)

// telnetTimeout bounds reaching a telnet server, as a console server that does not answer is said
// so, not waited on for TCP's minutes.
const telnetTimeout = 15 * time.Second

func (c *Core) onOpenTelnet(o *cpb.OpenTelnet) {
	open := o.GetTerminal()
	id := open.GetTerminalId()
	c.wantSize(id, int(open.GetColumns()), int(open.GetRows()))
	c.mu.Lock()
	reused := id == 0 || c.usedIDs[id]
	var conn *connecting
	if !reused {
		c.usedIDs[id] = true
		c.opening[id] = nil
		ctx, cancel := context.WithCancel(c.ctx)
		conn = &connecting{cancel: cancel}
		c.connecting[id] = conn
		go c.connectTelnet(ctx, id, conn, open, o.GetHost(), int(o.GetPort()))
	}
	c.mu.Unlock()
	if reused {
		c.log(cpb.Log_LEVEL_ERROR, fmt.Sprintf("terminal id %d is zero or was used before", id))
	}
}

func (c *Core) connectTelnet(ctx context.Context, id uint64, conn *connecting, open *pb.TerminalOpen, host string,
	port int) {
	defer conn.cancel()
	asker := newAsker(c, id)
	finish := func(err error) {
		c.mu.Lock()
		delete(c.connecting, id)
		closed := conn.closed
		c.mu.Unlock()
		switch {
		case err == nil:
		case closed:
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Closed{Closed: &pb.TerminalClosed{TerminalId: id}}})
		default:
			asker.failed(err)
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_OpenFailed{OpenFailed: openFailure(err)}})
		}
		c.post(func() { c.opened(id) })
	}
	triggers, err := compileTriggers(open.GetTriggers())
	if err != nil {
		finish(err)
		return
	}
	if port == 0 {
		port = 23
	}
	cols, rows := int(open.GetColumns()), int(open.GetRows())
	if cols <= 0 || rows <= 0 {
		cols, rows = 80, 24
	}
	address := net.JoinHostPort(host, strconv.Itoa(port))
	asker.progress(cpb.ConnectProgress_STAGE_REACHING, "Connecting to "+address+" over telnet, not encrypted")
	began := time.Now()
	dial, cancel := context.WithTimeout(ctx, telnetTimeout)
	link, err := telnet.Dial(dial, address, cols, rows)
	cancel()
	if err != nil {
		finish(err)
		return
	}
	if ctx.Err() != nil { // closed while it connected
		link.Close()
		finish(ctx.Err())
		return
	}
	asker.progress(cpb.ConnectProgress_STAGE_SHELL, fmt.Sprintf("Reached %s in %d ms", address,
		time.Since(began).Milliseconds()))
	c.attach(id, attachment{link: link, info: termhost.LinkInfo{Columns: cols, Rows: rows}, triggers: triggers})
	finish(nil)
}

// onListSerialPorts answers the host editor with a host's serial ports
// (Docs/design/02-CONNECTIONS.md §6): over a connection to it, with what a login needs asked, by
// the keeper program there — put there first when it is not, as a console on the host needs it
// anyway.
func (c *Core) onListSerialPorts(l *cpb.ListSerialPorts) {
	answer := &cpb.SerialPorts{RequestId: l.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_SerialPorts{SerialPorts: answer}}) }()
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		answer.Error = "the core was not started"
		return
	}
	d := l.GetDestination()
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump()}, c.routeEnv(start))
	if err != nil {
		answer.Error = err.Error()
		return
	}
	asker := &asker{c: c}
	dialer := c.dialer(start)
	client, release, err := c.pool.Get(c.ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		client, err := dialer.Dial(ctx, hops, asker)
		if err == nil {
			c.offerDeviceKey(ctx, asker, client, start, sshc.RouteKey(hops))
		}
		return client, err
	})
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	hk := c.hostKeeper(client, start, nil)
	if hk.err != nil {
		answer.Error = hk.err.Error()
		return
	}
	ports, err := keeperssh.SerialPorts(client, hk.program)
	if err != nil {
		answer.Error = err.Error()
		return
	}
	for _, p := range ports {
		answer.Ports = append(answer.Ports, &cpb.SerialPort{Path: p.Path, Name: p.Name})
	}
}
