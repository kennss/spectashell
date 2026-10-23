// describe_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: what sdTerm grew the keeper by (Docs/KEEPER.md): a client taken over is told so
// (ErrTakenOver) instead of seeing its connection simply end; List reads each keeper's
// description without connecting — the client holding it keeps it — and drops descriptions whose
// keeper is gone, and says who holds the keeper, whether a client is attached and how the
// program ended; a connection is any stream (NewConn), as a relay over SSH is; and the folder of
// keepers must be the user's own (EnsurePrivateDir).

//go:build unix

package keeper

import (
	"errors"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestATakenOverClientIsToldSo(t *testing.T) {
	dir := shortDir(t)
	first := startKeeper(t, dir, "t1", []string{"/bin/sh"})
	firstEnd := make(chan error, 1)
	go func() {
		firstEnd <- first.ReadEvents(Events{Output: func([]byte) {}, ReplayEnd: func() {}, Exit: func(Exit) {}})
	}()
	second, err := Dial(SocketPath(dir, "t1"))
	if err != nil {
		t.Fatal(err)
	}
	defer second.Hangup()
	select {
	case err := <-firstEnd:
		if !errors.Is(err, ErrTakenOver) {
			t.Fatalf("the first client's connection ended with %v, want ErrTakenOver", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("the first client was never told")
	}
	// The program still runs, for the second client.
	r := record(second)
	_ = second.Input([]byte("echo still-here\n"))
	r.wait(t, "the second client's echo", func(out string, _ int, _ *Exit) bool {
		return strings.Contains(out, "still-here")
	})
}

func TestListReadsDescriptionsWithoutTakingOver(t *testing.T) {
	dir := shortDir(t)
	c := startKeeper(t, dir, "d1", []string{"/bin/sh"})
	r := record(c)
	r.wait(t, "the replay", func(_ string, replayEnd int, _ *Exit) bool { return replayEnd >= 0 })
	if err := c.SetMeta(Meta{Owner: "test-owner", Persist: true, Title: "build", Directory: dir,
		Client: "Test iPad"}); err != nil {
		t.Fatal(err)
	}
	var found []Description
	waitFor(t, "the description with the new meta", func() bool {
		found = List(dir)
		return len(found) == 1 && found[0].Meta.Title == "build"
	})
	d := found[0]
	if d.KeeperID != "d1" || d.Version != Version || d.PID <= 0 || d.KeeperPID <= 0 || d.Exited || d.Meta.Directory != dir ||
		!d.Attached || d.Meta.Client != "Test iPad" || d.Exit != nil {
		t.Fatalf("description = %+v", d)
	}
	info, err := os.Stat(DescriptionPath(SocketPath(dir, "d1")))
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("description mode = %o, want 600", info.Mode().Perm())
	}
	// Listing did not take the keeper over: the client still types into its shell.
	_ = c.Input([]byte("echo listed-and-kept\n"))
	r.wait(t, "the echo after listing", func(out string, _ int, _ *Exit) bool {
		return strings.Contains(out, "listed-and-kept")
	})
	// The program's end is described, with its code.
	_ = c.Input([]byte("exit 3\n"))
	r.wait(t, "the exit", func(_ string, _ int, exit *Exit) bool { return exit != nil })
	waitFor(t, "the exited description", func() bool {
		found = List(dir)
		return len(found) == 1 && found[0].Exited && found[0].Exit != nil && found[0].Exit.Code == 3
	})
	// A client that leaves is no longer attached; the device it named stays, as the last to hold it.
	c.Close()
	waitFor(t, "the detached description", func() bool {
		found = List(dir)
		return len(found) == 1 && !found[0].Attached && found[0].Meta.Client == "Test iPad"
	})
	// The keeper's end removes the description.
	again, err := Dial(SocketPath(dir, "d1"))
	if err != nil {
		t.Fatal(err)
	}
	again.Hangup()
	waitFor(t, "the description to go", func() bool { return len(List(dir)) == 0 })
}

func TestListDropsDescriptionsOfKeepersThatAreGone(t *testing.T) {
	dir := shortDir(t)
	// A keeper killed outright leaves its socket and description behind.
	stale := filepath.Join(dir, "gone.json")
	if err := os.WriteFile(stale, []byte(`{"version":1,"keeper_id":"gone","keeper_pid":999999999}`), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "gone.sock"), nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if found := List(dir); len(found) != 0 {
		t.Fatalf("List = %+v, want nothing", found)
	}
	for _, name := range []string{"gone.json", "gone.sock"} {
		if _, err := os.Stat(filepath.Join(dir, name)); !os.IsNotExist(err) {
			t.Fatalf("%s was left behind (%v)", name, err)
		}
	}
}

// onlyStream hides everything a socket is beyond a byte stream, as a relay over SSH would be.
type onlyStream struct{ io.ReadWriteCloser }

func TestAConnectionIsAnyStream(t *testing.T) {
	dir := shortDir(t)
	first := startKeeper(t, dir, "s1", []string{"/bin/sh"})
	first.Close()
	raw, err := net.Dial("unix", SocketPath(dir, "s1"))
	if err != nil {
		t.Fatal(err)
	}
	c, err := NewConn(onlyStream{raw})
	if err != nil {
		t.Fatal(err)
	}
	defer c.Hangup()
	if c.Hello.KeeperID != "s1" {
		t.Fatalf("Hello = %+v", c.Hello)
	}
	r := record(c)
	_ = c.Input([]byte("echo over-a-stream\n"))
	r.wait(t, "the echo over a stream", func(out string, _ int, _ *Exit) bool {
		return strings.Contains(out, "over-a-stream")
	})
}

func TestAStreamWithNoHelloIsClosed(t *testing.T) {
	a, b := net.Pipe()
	defer b.Close()
	start := time.Now()
	if _, err := NewConn(a); err == nil {
		t.Fatal("NewConn succeeded without a Hello")
	}
	if waited := time.Since(start); waited < helloTimeout {
		t.Fatalf("gave up after %v, before helloTimeout", waited)
	}
}

func TestTheKeepersFolderMustBeTheUsersOwn(t *testing.T) {
	dir := shortDir(t)
	open := filepath.Join(dir, "open")
	if err := os.Mkdir(open, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := EnsurePrivateDir(open); err == nil {
		t.Fatal("a folder others can read was accepted")
	}
	link := filepath.Join(dir, "link")
	if err := os.Symlink(dir, link); err != nil {
		t.Fatal(err)
	}
	if err := EnsurePrivateDir(link); err == nil {
		t.Fatal("a symbolic link was accepted")
	}
	mine := filepath.Join(dir, "mine")
	if err := EnsurePrivateDir(mine); err != nil {
		t.Fatalf("a new private folder was refused: %v", err)
	}
	t.Setenv("SDTERM_TEST_KEEPERS", mine)
	got, err := Place{TempName: "unused", AppSupportName: "unused", Override: "SDTERM_TEST_KEEPERS"}.Dir()
	if err != nil || got != mine {
		t.Fatalf("Place.Dir with the override = %q, %v", got, err)
	}
}

// waitFor polls cond until it holds; what fails the test after 5 seconds.
func waitFor(t *testing.T, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for !cond() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// What runs in the shell reaches the client: the shell at its prompt, then the program the user
// started in front, with its process id.
func TestTheClientHearsWhatRunsInTheShell(t *testing.T) {
	dir := shortDir(t)
	c := startKeeper(t, dir, "i1", []string{"/bin/sh"})
	defer c.Hangup()
	infos := make(chan Info, 64)
	go func() {
		_ = c.ReadEvents(Events{Output: func([]byte) {}, ReplayEnd: func() {}, Exit: func(Exit) {},
			Info: func(i Info) { infos <- i }})
	}()
	waitInfo := func(what string, ok func(Info) bool) Info {
		t.Helper()
		deadline := time.After(10 * time.Second)
		for {
			select {
			case i := <-infos:
				if ok(i) {
					return i
				}
			case <-deadline:
				t.Fatalf("no Info with %s", what)
			}
		}
	}
	shell := waitInfo("the shell in front", func(i Info) bool { return i.Program == "sh" })
	_ = c.Input([]byte("sleep 30\n"))
	sleep := waitInfo("sleep in front", func(i Info) bool { return i.Program == "sleep 30" })
	if sleep.ProgramPID == 0 || sleep.ProgramPID == shell.ProgramPID {
		t.Fatalf("sleep's pid %d, the shell's %d", sleep.ProgramPID, shell.ProgramPID)
	}
}
