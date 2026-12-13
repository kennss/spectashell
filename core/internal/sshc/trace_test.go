// trace_test.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-12-13
//
// Purpose: a connection's trace (trace.go) against the test server: reaching the host, its key
// asked about and trusted, then known, the login and what it asked — in that order of stages,
// and never with what was typed.

//go:build unix

package sshc

import (
	"path/filepath"
	"strings"
	"sync"
	"testing"

	"github.com/kennss/spectashell/core/internal/sshtest"
)

// tracer is a prompter that also records the trace.
type tracer struct {
	*prompter
	mu     sync.Mutex
	stages []Stage
	lines  []string
}

func (t *tracer) Trace(stage Stage, line string) {
	t.mu.Lock()
	t.stages = append(t.stages, stage)
	t.lines = append(t.lines, line)
	t.mu.Unlock()
}

func (t *tracer) trace() ([]Stage, []string) {
	t.mu.Lock()
	defer t.mu.Unlock()
	return append([]Stage(nil), t.stages...), append([]string(nil), t.lines...)
}

// has says whether a line of lines holds each of words, in order.
func has(lines []string, words ...string) bool {
	next := 0
	for _, line := range lines {
		if next < len(words) && strings.Contains(line, words[next]) {
			next++
		}
	}
	return next == len(words)
}

func TestAConnectionIsTracedStageByStageWithoutWhatWasTyped(t *testing.T) {
	const password = "correct horse battery staple"
	s := (&sshtest.Server{Password: password}).Start(t)
	d := &Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(t.TempDir(), "known_hosts")}}
	hop := hopTo(s, "u")

	first := &tracer{prompter: &prompter{trust: true, secrets: map[string]string{"password": password}}}
	c, err := d.Dial(ctx(t), []Hop{hop}, first)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	stages, lines := first.trace()
	for i := 1; i < len(stages); i++ {
		if stages[i] < stages[i-1] {
			t.Fatalf("stage %d after %d at line %d: %q", stages[i], stages[i-1], i, lines)
		}
	}
	label := hop.Label()
	if !has(lines, "Connecting to "+label, "Reached 127.0.0.1", label+" presented its key", "No key is trusted",
		"Trusted it", "Asking for "+label+"'s password", "Logged in to "+label+" with what was typed") {
		t.Fatalf("the trace: %q", lines)
	}
	for _, line := range lines {
		if strings.Contains(line, password) {
			t.Fatalf("the password is in the trace: %q", line)
		}
	}

	again := &tracer{prompter: &prompter{secrets: map[string]string{"password": password}}}
	c, err = d.Dial(ctx(t), []Hop{hop}, again)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if _, lines := again.trace(); !has(lines, "presented its key", "It is the key trusted for") {
		t.Fatalf("the second trace: %q", lines)
	}
}
