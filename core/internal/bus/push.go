// push.go
// Author: Kennt Kim
// Created: 2026-10-30 · Last updated: 2026-12-13
//
// Purpose: the core's part of push (Docs/design/08-PUSH.md): whether this device is in front,
// told to every keeper attached as a lease (SetFront; KEEPER.md §2.2) — at once, again every
// frontEvery while it is, at each attach, and as it goes away — and the keeper program's push
// command run on a host or this Mac for the app (PushCommand), which writes a device's
// registration there with a signing key made there.
//
// Notes:
// - The lease is frontLease, renewed every frontEvery: two renewals may be lost before it runs out,
//   and a device that stops renewing (suspended, offline) stops counting within frontLease.
// - The app says the device went away before iOS suspends it; a keeper that never hears it — the
//   connection already gone — sees the lease run out.

package bus

import (
	"bytes"
	"context"
	"errors"
	"os/exec"
	"strings"
	"time"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/keeperssh"
	"github.com/kennss/spectashell/core/internal/sshc"
)

const (
	frontLease = 90 * time.Second
	frontEvery = 30 * time.Second
)

// onSetFront records whether the device is in front and tells every keeper attached.
func (c *Core) onSetFront(f *cpb.SetFront) {
	c.mu.Lock()
	was := c.front
	c.front = f.GetFront()
	if c.front && c.frontStop == nil {
		stop := make(chan struct{})
		c.frontStop = stop
		go c.renewFront(stop)
	}
	if !c.front && c.frontStop != nil {
		close(c.frontStop)
		c.frontStop = nil
	}
	terminals := c.keeperTerminals()
	c.mu.Unlock()
	if was == f.GetFront() && !f.GetFront() {
		return // away already: nothing to tell
	}
	lease := time.Duration(0)
	if f.GetFront() {
		lease = frontLease
	}
	for _, t := range terminals {
		t.host.SetFront(lease)
	}
}

// renewFront renews the lease of every keeper attached until stop.
func (c *Core) renewFront(stop chan struct{}) {
	tick := time.NewTicker(frontEvery)
	defer tick.Stop()
	for {
		select {
		case <-stop:
			return
		case <-c.done:
			return
		case <-tick.C:
			c.mu.Lock()
			terminals := c.keeperTerminals()
			c.mu.Unlock()
			for _, t := range terminals {
				t.host.SetFront(frontLease)
			}
		}
	}
}

// keeperTerminals are the terminals whose program is a keeper's. Called with mu held.
func (c *Core) keeperTerminals() []*terminal {
	var out []*terminal
	for _, t := range c.terminals {
		if t.keeperID != "" && t.host != nil {
			out = append(out, t)
		}
	}
	return out
}

// frontNow tells a terminal just attached the lease, when the device is in front.
func (c *Core) frontNow(t *terminal) {
	c.mu.Lock()
	front := c.front
	c.mu.Unlock()
	if front && t.keeperID != "" {
		t.host.SetFront(frontLease)
	}
}

// onPushCommand runs `spectashell-keeper push …` where the app asks.
func (c *Core) onPushCommand(r *cpb.PushCommand) {
	answer := &cpb.PushCommandDone{RequestId: r.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_PushCommandDone{PushCommandDone: answer}}) }()
	switch r.GetCommand() {
	case "add", "remove", "list":
	default:
		answer.Error = "no such push command"
		return
	}
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		answer.Error = "the core was not started"
		return
	}
	args := append([]string{"push", r.GetCommand()}, r.GetArgs()...)
	if r.GetHere() {
		// This Mac's own keepers, started by the keeper program the app carries.
		if start.GetKeeperPath() == "" {
			answer.Error = "this device keeps no shells"
			return
		}
		ctx, cancel := context.WithTimeout(c.ctx, 30*time.Second)
		defer cancel()
		cmd := exec.CommandContext(ctx, start.GetKeeperPath(), args...)
		cmd.Stdin = bytes.NewReader(r.GetInput())
		out, err := cmd.Output()
		if err != nil {
			answer.Error = commandError(err)
			return
		}
		answer.Output = out
		return
	}
	d := r.GetDestination()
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
	out, err := keeperssh.Push(client, hk.program, r.GetCommand(), r.GetArgs(), r.GetInput())
	if err != nil {
		answer.Error = err.Error()
		return
	}
	answer.Output = out
}

// commandError is a local command's failure in its own words.
func commandError(err error) string {
	var exit *exec.ExitError
	if errors.As(err, &exit) && len(exit.Stderr) > 0 {
		return strings.TrimSpace(string(exit.Stderr))
	}
	return err.Error()
}
