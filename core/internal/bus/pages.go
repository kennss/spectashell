// pages.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-12-13
//
// Purpose: a coding agent's commands to the pages beside its shell (Docs/design/05-WINDOWS.md §3),
// as the core takes them: on the Mac at this device's socket among its own keepers (listenPages),
// on a host from the relay each connection to it runs (relayPages); each passed to the app as a
// PageCommand for the agent's terminal, and the app's PageReply passed back.
//
// Notes:
// - A host drives only its own shells' pages: a request is taken for a keeper whose terminal is
//   attached over the connection it came by, or over another to the same machine (its machine
//   id, hostFacts.machine: a device reaching a machine at two addresses runs a relay over each,
//   and the newest holds the socket); the Mac's socket takes requests for its local terminals
//   only.
// - A relay starts with a connection's keeper (hostKeeper), once per connection, and ends with
//   it. A relay that fails is logged, and the connection works on without pages for agents.
// - The app answers every command; one it does not answer within pageReplyTimeout is answered as
//   not done, so an agent never waits forever.

//go:build unix

package bus

import (
	"fmt"
	"time"

	"github.com/kennss/spectashell-keeper/host/pages"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/keeperssh"
	"github.com/kennss/spectashell/core/internal/sshc"
)

// pageReplyTimeout is how long the core waits for the app's reply to a page command: a wait
// lasts at most 30 seconds, and the app answers every other command at once.
const pageReplyTimeout = 75 * time.Second

// listenPages listens at this device's socket among the Mac's keepers in dir, for agents in its
// local shells.
func (c *Core) listenPages(dir, deviceID string) {
	if deviceID == "" {
		return
	}
	folder, err := pages.Dir(dir)
	if err == nil {
		var ln *pages.Listener
		ln, err = pages.Listen(pages.DeviceSocket(folder, deviceID), func(r pages.Request) pages.Reply {
			return c.pageRequest(nil, r)
		})
		if err == nil {
			c.mu.Lock()
			old := c.pagesHere
			c.pagesHere = ln
			c.mu.Unlock()
			if old != nil {
				old.Close()
			}
		}
	}
	if err != nil {
		c.log(cpb.Log_LEVEL_ERROR, "agents in this Mac's shells cannot use pages: "+err.Error())
	}
}

// relayPages runs this device's pages relay over client, for agents in its shells there, until the
// connection ends.
func (c *Core) relayPages(client *sshc.Client, program keeperssh.Program, start *cpb.Start) {
	if start.GetDeviceId() == "" {
		return
	}
	host := client.Hop.Label()
	err := keeperssh.RelayPages(client, program, pages.DeviceName(start.GetDeviceId()),
		func(r pages.Request) pages.Reply { return c.pageRequest(client, r) }, nil)
	select {
	case <-client.Done():
		return // the connection ended: so did the relay
	default:
	}
	if err != nil {
		c.log(cpb.Log_LEVEL_ERROR, fmt.Sprintf("agents in shells on %s cannot use pages: %v", host, err))
	}
}

// pageRequest passes r, which came by client (nil: this Mac's socket), to the app for its
// terminal, and returns the app's reply.
func (c *Core) pageRequest(client *sshc.Client, r pages.Request) pages.Reply {
	t := c.terminalOfKeeper(client, r.Keeper)
	if t == nil {
		return pages.Reply{Error: "SpectaShell has this shell open no more."}
	}
	c.mu.Lock()
	c.nextPageCommand++
	id := c.nextPageCommand
	wait := make(chan *cpb.PageReply, 1)
	c.pageWaits[id] = wait
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		delete(c.pageWaits, id)
		c.mu.Unlock()
	}()
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_PageCommand{PageCommand: &cpb.PageCommand{Id: id, TerminalId: t.id,
		Command: r.Command, Port: uint32(max(r.Port, 0)), Args: string(r.Args)}}})
	select {
	case reply := <-wait:
		out := pages.Reply{Error: reply.GetError(), Text: reply.GetText(), Image: reply.GetImage()}
		if p := reply.GetPage(); p != nil {
			out.Page = &pages.Page{Port: int(p.GetPort()), Path: p.GetPath(), Title: p.GetTitle(), Host: p.GetHost()}
		}
		return out
	case <-time.After(pageReplyTimeout):
		return pages.Reply{Error: "SpectaShell did not answer."}
	case <-c.ctx.Done():
		return pages.Reply{Error: "SpectaShell quit."}
	}
}

// terminalOfKeeper is the terminal of keeper id attached over client or over another connection to
// its machine — or, for client nil, the local terminal of keeper id; nil when there is none.
func (c *Core) terminalOfKeeper(client *sshc.Client, id string) *terminal {
	if id == "" {
		return nil
	}
	c.mu.Lock()
	var found *terminal
	for _, t := range c.terminals {
		if t.keeperID == id {
			found = t
			break
		}
	}
	c.mu.Unlock()
	switch {
	case found == nil:
		return nil
	case client == nil || found.client == nil:
		if client == nil && found.client == nil {
			return found
		}
		return nil
	case found.client == client:
		return found
	}
	machine := c.hostFactsOf(client).machine
	if machine != "" && c.hostFactsOf(found.client).machine == machine {
		return found
	}
	return nil
}

// onPageReply hands the app's reply to the request waiting for it.
func (c *Core) onPageReply(r *cpb.PageReply) {
	c.mu.Lock()
	wait := c.pageWaits[r.GetId()]
	c.mu.Unlock()
	if wait != nil {
		select {
		case wait <- r:
		default:
		}
	}
}
