// pool.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: connections shared by the terminals on one host (Docs/DESIGN.md §5.2): a second pane
// opened to a host takes a new shell on the connection already there, so the user is not asked for
// a password or a code again, and the connection ends with its last terminal.
//
// Notes:
// - A connection is shared by route (every hop's user, host and port, and the ProxyCommand).
// - Terminals that open while the connection is still being made wait for it, so one login is
//   asked for, not one per pane. If that login fails or is turned down, each waiting terminal
//   makes its own attempt in turn.
// - A connection that ended (the network, the host) is dropped from the pool at once; the next
//   terminal makes a new one.

package sshc

import (
	"context"
	"strings"
	"sync"
)

// Pool shares connections.
type Pool struct {
	mu      sync.Mutex
	entries map[string]*poolEntry
}

type poolEntry struct {
	ready  chan struct{} // closed once the dial ended
	client *Client
	err    error
	refs   int
}

// RouteKey names a route's connection.
func RouteKey(hops []Hop) string {
	parts := make([]string, len(hops))
	for i, h := range hops {
		parts[i] = h.User + "@" + h.Address()
		if h.ProxyCommand != "" {
			parts[i] += " (" + h.ProxyCommand + ")"
		}
	}
	return strings.Join(parts, " > ")
}

// Get returns the connection for key, dialing it when there is none, and the function to call
// when the terminal is done with it.
func (p *Pool) Get(ctx context.Context, key string, dial func(context.Context) (*Client, error)) (*Client, func(), error) {
	for {
		p.mu.Lock()
		if p.entries == nil {
			p.entries = map[string]*poolEntry{}
		}
		e := p.entries[key]
		if e == nil {
			e = &poolEntry{ready: make(chan struct{}), refs: 1}
			p.entries[key] = e
			p.mu.Unlock()
			e.client, e.err = dial(ctx)
			p.mu.Lock()
			if e.err != nil {
				delete(p.entries, key)
			} else {
				go p.dropWhenDone(key, e)
			}
			close(e.ready)
			p.mu.Unlock()
			if e.err != nil {
				return nil, nil, e.err
			}
			return e.client, p.release(key, e), nil
		}
		select {
		case <-e.ready:
		default:
			p.mu.Unlock()
			select {
			case <-e.ready:
			case <-ctx.Done():
				return nil, nil, ctx.Err()
			}
			p.mu.Lock()
		}
		if e.err == nil && p.entries[key] == e {
			e.refs++
			p.mu.Unlock()
			return e.client, p.release(key, e), nil
		}
		p.mu.Unlock() // that dial failed, or its connection ended: try again
		if err := ctx.Err(); err != nil {
			return nil, nil, err
		}
	}
}

func (p *Pool) release(key string, e *poolEntry) func() {
	var once sync.Once
	return func() {
		once.Do(func() {
			p.mu.Lock()
			e.refs--
			last := e.refs == 0
			if last && p.entries[key] == e {
				delete(p.entries, key)
			}
			p.mu.Unlock()
			if last {
				e.client.Close()
			}
		})
	}
}

func (p *Pool) dropWhenDone(key string, e *poolEntry) {
	<-e.client.Done()
	p.mu.Lock()
	if p.entries[key] == e {
		delete(p.entries, key)
	}
	p.mu.Unlock()
}
