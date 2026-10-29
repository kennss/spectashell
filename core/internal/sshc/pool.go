// pool.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-30
//
// Purpose: connections shared by the terminals on one host (Docs/design/02-CONNECTIONS.md §2): a
// second pane opened to a host takes a new shell on the connection already there, so the user is
// not asked for a password or a code again, and the connection ends with its last terminal.
//
// Notes:
// - A connection is shared by route (every hop's user, host and port, and the ProxyCommand).
// - Terminals that open while the connection is still being made wait for it, so one login is
//   asked for, not one per pane. If that login fails or is turned down, each waiting terminal
//   makes its own attempt in turn.
// - A connection that ended (the network, the host) is dropped from the pool at once; the next
//   terminal makes a new one.
// - A connection outlives its last terminal by Linger, so what follows at once — attaching to the
//   keepers a list found, a pane closed and another opened — does not log in again.
// - Check asks every connection to answer within a time, and closes those that do not: after the
//   app comes back to the front, the Mac wakes or the network changes, a dead connection can look
//   alive for minutes (02-CONNECTIONS.md §4).

package sshc

import (
	"context"
	"strings"
	"sync"
	"time"
)

// Linger is how long a connection outlives its last terminal.
const Linger = 10 * time.Second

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
	linger *time.Timer // set while no terminal holds it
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

// Holds says whether key has a connection, or one being made: Get would not dial.
func (p *Pool) Holds(key string) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	e := p.entries[key]
	if e == nil {
		return false
	}
	select {
	case <-e.ready:
		return e.err == nil && !e.client.ended()
	default:
		return true
	}
}

// Routes returns the connections made and not ended, by their keys (RouteKey).
func (p *Pool) Routes() map[string]*Client {
	p.mu.Lock()
	defer p.mu.Unlock()
	clients := map[string]*Client{}
	for key, e := range p.entries {
		select {
		case <-e.ready:
			if e.err == nil && !e.client.ended() {
				clients[key] = e.client
			}
		default:
		}
	}
	return clients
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
		if e.err == nil && p.entries[key] == e && e.client.ended() {
			delete(p.entries, key) // ended, and not yet dropped (dropWhenDone)
		}
		if e.err == nil && p.entries[key] == e {
			e.refs++
			if e.linger != nil {
				e.linger.Stop()
				e.linger = nil
			}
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
			defer p.mu.Unlock()
			e.refs--
			if e.refs > 0 {
				return
			}
			e.linger = time.AfterFunc(Linger, func() {
				p.mu.Lock()
				done := e.refs == 0
				if done && p.entries[key] == e {
					delete(p.entries, key)
				}
				p.mu.Unlock()
				if done {
					e.client.Close()
				}
			})
		})
	}
}

// Check asks every connection to answer within timeout, and closes each that does not; it returns
// once all have answered or been closed.
func (p *Pool) Check(timeout time.Duration) {
	p.mu.Lock()
	var clients []*Client
	for _, e := range p.entries {
		select {
		case <-e.ready:
			if e.client != nil {
				clients = append(clients, e.client)
			}
		default: // still connecting
		}
	}
	p.mu.Unlock()
	var wg sync.WaitGroup
	for _, c := range clients {
		wg.Add(1)
		go func() {
			defer wg.Done()
			c.Check(timeout)
		}()
	}
	wg.Wait()
}

// Close closes every connection (the core stops).
func (p *Pool) Close() {
	p.mu.Lock()
	entries := p.entries
	p.entries = nil
	p.mu.Unlock()
	for _, e := range entries {
		select {
		case <-e.ready:
			if e.client != nil {
				e.client.Close()
			}
		default:
		}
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
