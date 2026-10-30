// limits.go
// Author: Kennt Kim
// Created: 2026-10-30 · Last updated: 2026-10-30
//
// Purpose: the relay's limits and what it counts (Docs/design/08-PUSH.md §5.3, §7.3): token buckets
// per host key and per device, room of its own for a permission request so a runaway loop on one
// host neither floods the phone nor starves another host's, registrations per address prefix, the
// nonces seen within the time window — all in memory, never written — and hourly counts without
// identifiers.
//
// Notes:
// - A bucket holds `burst` and refills at `rate` per second. Buckets untouched for an hour are
//   forgotten, which a full bucket would be anyway.
// - An address is counted by its /32 (IPv4) or /64 (IPv6), and only for the hour it counts.

package main

import (
	"log"
	"math"
	"net/netip"
	"strconv"
	"sync"
	"time"
)

// bucket is a token bucket.
type bucket struct {
	tokens float64
	at     time.Time
}

// Buckets are token buckets by name.
type Buckets struct {
	mu    sync.Mutex
	rate  float64 // tokens per second
	burst float64
	m     map[string]*bucket
}

func NewBuckets(perMinute, burst float64) *Buckets {
	return &Buckets{rate: perMinute / 60, burst: burst, m: map[string]*bucket{}}
}

// Take takes a token from name's bucket; when there is none it says how long until there is.
func (b *Buckets) Take(name string, now time.Time) (bool, time.Duration) {
	b.mu.Lock()
	defer b.mu.Unlock()
	k := b.m[name]
	if k == nil {
		k = &bucket{tokens: b.burst, at: now}
		b.m[name] = k
	}
	k.tokens = math.Min(b.burst, k.tokens+now.Sub(k.at).Seconds()*b.rate)
	k.at = now
	if k.tokens >= 1 {
		k.tokens--
		return true, 0
	}
	return false, time.Duration((1 - k.tokens) / b.rate * float64(time.Second))
}

// Forget drops buckets untouched since `before`.
func (b *Buckets) Forget(before time.Time) {
	b.mu.Lock()
	defer b.mu.Unlock()
	for name, k := range b.m {
		if k.at.Before(before) {
			delete(b.m, name)
		}
	}
}

// Limits are the relay's limits (08-PUSH.md §5.3).
type Limits struct {
	perKey       *Buckets // 20 a minute, a burst of 10
	perDevice    *Buckets // 60 a minute
	perDeviceH   *Buckets // 600 an hour
	urgentPerKey *Buckets // a permission request beyond the others: 5 a minute
	register     *Buckets // 30 an hour per address prefix
}

func NewLimits() *Limits {
	return &Limits{
		perKey:       NewBuckets(20, 10),
		perDevice:    NewBuckets(60, 60),
		perDeviceH:   NewBuckets(10, 600), // 600 an hour: 10 a minute, a full hour's worth at once
		urgentPerKey: NewBuckets(5, 5),
		register:     NewBuckets(0.5, 30),
	}
}

// Push says whether a push of key under device may go now; if not, when to try again. A permission
// request (`timeSensitive`) past the other limits still goes within its own.
func (l *Limits) Push(key, device string, timeSensitive bool, now time.Time) (bool, time.Duration) {
	ok1, wait1 := l.perKey.Take(key, now)
	ok2, wait2 := l.perDevice.Take(device, now)
	ok3, wait3 := l.perDeviceH.Take(device, now)
	if ok1 && ok2 && ok3 {
		return true, 0
	}
	if timeSensitive {
		if ok, _ := l.urgentPerKey.Take(key, now); ok {
			return true, 0
		}
	}
	return false, max(wait1, wait2, wait3)
}

// Register says whether an address may register now.
func (l *Limits) Register(addr string, now time.Time) (bool, time.Duration) {
	return l.register.Take(prefix(addr), now)
}

// Forget drops what was not touched for an hour.
func (l *Limits) Forget(now time.Time) {
	before := now.Add(-time.Hour)
	for _, b := range []*Buckets{l.perKey, l.perDevice, l.perDeviceH, l.urgentPerKey, l.register} {
		b.Forget(before)
	}
}

// prefix is the part of an address a limit counts: its /32 or its /64.
func prefix(addr string) string {
	a, err := netip.ParseAddr(addr)
	if err != nil {
		return "unknown"
	}
	if a.Is4() || a.Is4In6() {
		return a.Unmap().String()
	}
	p, _ := a.Prefix(64)
	return p.String()
}

// Nonces are the nonces seen within the time window (08-PUSH.md §5.1).
type Nonces struct {
	mu     sync.Mutex
	seen   map[string]time.Time
	window time.Duration
}

func NewNonces(window time.Duration) *Nonces {
	return &Nonces{seen: map[string]time.Time{}, window: window}
}

// Fresh records nonce and says whether it was not seen within the window.
func (n *Nonces) Fresh(nonce string, now time.Time) bool {
	n.mu.Lock()
	defer n.mu.Unlock()
	if at, ok := n.seen[nonce]; ok && now.Sub(at) < 2*n.window {
		return false
	}
	n.seen[nonce] = now
	return true
}

// Forget drops nonces older than twice the window: their requests' times are refused anyway.
func (n *Nonces) Forget(now time.Time) {
	n.mu.Lock()
	defer n.mu.Unlock()
	for nonce, at := range n.seen {
		if now.Sub(at) >= 2*n.window {
			delete(n.seen, nonce)
		}
	}
}

// Counters are what the relay counts, per hour, without identifiers (08-PUSH.md §7.3).
type Counters struct {
	mu       sync.Mutex
	pushes   int
	limited  int
	answers  map[string]int
	refused  int
	register int
}

func NewCounters() *Counters { return &Counters{answers: map[string]int{}} }

func (c *Counters) Push()     { c.add(func() { c.pushes++ }) }
func (c *Counters) Limited()  { c.add(func() { c.limited++ }) }
func (c *Counters) Refused()  { c.add(func() { c.refused++ }) }
func (c *Counters) Register() { c.add(func() { c.register++ }) }

// Answer counts an answer of APNs by its status and reason.
func (c *Counters) Answer(a Answer) {
	c.add(func() {
		name := "200"
		if a.Status != 200 {
			name = strconv.Itoa(a.Status) + " " + a.Reason
		}
		c.answers[name]++
	})
}

func (c *Counters) add(f func()) {
	c.mu.Lock()
	defer c.mu.Unlock()
	f()
}

// Log writes the hour's counts and starts again.
func (c *Counters) Log() {
	c.mu.Lock()
	defer c.mu.Unlock()
	log.Printf("hour: %d pushes, %d limited, %d refused, %d registrations, APNs %v",
		c.pushes, c.limited, c.refused, c.register, c.answers)
	c.pushes, c.limited, c.refused, c.register = 0, 0, 0, 0
	c.answers = map[string]int{}
}
