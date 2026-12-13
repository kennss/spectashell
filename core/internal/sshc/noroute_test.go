// noroute_test.go
// Author: Kennt Kim
// Created: 2026-10-27 · Last updated: 2026-12-13
//
// Purpose: a first hop's "no route to host" (dial.go, dialAgain): one that comes at once — the
// system refusing a new build the local network until it knows it — is tried again, and the
// connection made once it is let through, each try in the trace; another answer, one that took
// as long as the network's own, and one that never clears are given up on as they come.
//
// Notes:
// - The dial is a stand-in that answers as the system does: an *net.OpError over the connect
//   call's EHOSTUNREACH. The waits are shortened; nothing waits on the clock to see a result.

//go:build unix

package sshc

import (
	"context"
	"errors"
	"net"
	"os"
	"syscall"
	"testing"
	"time"
)

// noRoute is the error a dial to an address the system will not let this app reach gives.
func noRoute(errno syscall.Errno) error {
	return &net.OpError{Op: "dial", Net: "tcp", Err: &os.SyscallError{Syscall: "connect", Err: errno}}
}

// shortWaits makes the waits between tries short for a test, and puts them back after it.
func shortWaits(t *testing.T) {
	waits, once := noRouteWaits, atOnce
	noRouteWaits = []time.Duration{time.Millisecond, time.Millisecond, time.Millisecond, time.Millisecond}
	t.Cleanup(func() { noRouteWaits, atOnce = waits, once })
}

// answers is a dial that gives each of errs in turn, then a connection.
func answers(errs ...error) (func(context.Context) (net.Conn, error), *int) {
	tries := 0
	return func(context.Context) (net.Conn, error) {
		tries++
		if tries <= len(errs) {
			return nil, errs[tries-1]
		}
		a, b := net.Pipe()
		b.Close()
		return a, nil
	}, &tries
}

func TestAnAtOnceNoRouteIsTriedAgainUntilTheSystemLetsItThrough(t *testing.T) {
	shortWaits(t)
	dial, tries := answers(noRoute(syscall.EHOSTUNREACH), noRoute(syscall.EHOSTUNREACH))
	p := &tracer{prompter: &prompter{}}
	conn, err := dialAgain(context.Background(), p, "192.168.1.120:22", dial)
	if err != nil {
		t.Fatalf("dialAgain = %v", err)
	}
	conn.Close()
	if *tries != 3 {
		t.Fatalf("%d tries, want 3", *tries)
	}
	if _, lines := p.trace(); len(lines) != 2 || !has(lines, "No route to 192.168.1.120:22 yet", "Trying again") {
		t.Fatalf("the trace: %q", lines)
	}
}

func TestOtherAnswersAreGivenUpOnAsTheyCome(t *testing.T) {
	shortWaits(t)
	// Refused: the host is there, nothing listens.
	dial, tries := answers(noRoute(syscall.ECONNREFUSED))
	if _, err := dialAgain(context.Background(), &prompter{}, "box:22", dial); !errors.Is(err, syscall.ECONNREFUSED) || *tries != 1 {
		t.Fatalf("refused: %v after %d tries", err, *tries)
	}
	// No route that took as long as the network's own (no host on the link, after the ARP wait).
	atOnce = 0
	dial, tries = answers(noRoute(syscall.EHOSTUNREACH))
	if _, err := dialAgain(context.Background(), &prompter{}, "box:22", dial); !errors.Is(err, syscall.EHOSTUNREACH) || *tries != 1 {
		t.Fatalf("the network's no route: %v after %d tries", err, *tries)
	}
}

func TestANoRouteThatNeverClearsIsGivenUpOn(t *testing.T) {
	shortWaits(t)
	always := func(context.Context) (net.Conn, error) { return nil, noRoute(syscall.EHOSTUNREACH) }
	tries := 0
	counted := func(ctx context.Context) (net.Conn, error) { tries++; return always(ctx) }
	if _, err := dialAgain(context.Background(), &prompter{}, "box:22", counted); !errors.Is(err, syscall.EHOSTUNREACH) {
		t.Fatalf("dialAgain = %v", err)
	}
	if want := len(noRouteWaits) + 1; tries != want {
		t.Fatalf("%d tries, want %d", tries, want)
	}
	// A connecting stopped meanwhile stops trying.
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	tries = 0
	if _, err := dialAgain(ctx, &prompter{}, "box:22", counted); err == nil || tries != 1 {
		t.Fatalf("stopped: %v after %d tries", err, tries)
	}
}
