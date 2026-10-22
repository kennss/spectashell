// termhost_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: a terminal on a real keeper (this test binary re-run as `keep`): its frames show the
// program's output and the replay after a reattach; a terminal whose keeper another client took
// over is lost, not ended, and its program still runs; pacing holds at two frames the views have
// not applied and goes on at each ack; and what Prepare makes of a login shell and a command.

//go:build unix

package termhost

import (
	"os"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	pb "github.com/kennss/sdTerm/engine/gen/terminal/v1"
	"github.com/kennss/sdTerm/engine/keeper"
)

func TestMain(m *testing.M) {
	if os.Getenv("SDTERM_KEEPER_HELPER") == "1" {
		os.Exit(keeper.Main())
	}
	os.Exit(m.Run())
}

// shortDir is a private folder with a short path (a Unix socket's path is at most 104 bytes on macOS).
func shortDir(t *testing.T) string {
	t.Helper()
	dir, err := os.MkdirTemp("/tmp", "sdt")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	return dir
}

func startKeeper(t *testing.T, dir, id string, argv []string) *keeper.Conn {
	t.Helper()
	t.Setenv("SDTERM_KEEPER_HELPER", "1")
	prog, err := Prepare(Launch{Argv: argv, Dir: dir, Env: []string{"PATH=/usr/bin:/bin", "LANG=en_US.UTF-8"},
		TermProgram: "test"})
	if err != nil {
		t.Fatal(err)
	}
	c, err := keeper.Start([]string{os.Args[0]}, keeper.Config{Socket: keeper.SocketPath(dir, id), KeeperID: id,
		Path: prog.Path, Argv: prog.Argv, Dir: prog.Dir, Env: prog.Env, Columns: 40, Rows: 10,
		Meta: keeper.Meta{Owner: "test-owner", Persist: true}}, 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

// views stands for a terminal's views: it keeps the frames it is sent, and the screen they make.
type views struct {
	mu     sync.Mutex
	frames []*pb.TerminalFrame
	rows   map[uint32]string
	exit   *[2]any
	lost   *bool
}

func newViews() *views { return &views{rows: map[uint32]string{}} }

func (v *views) send(f *pb.TerminalFrame) {
	v.mu.Lock()
	defer v.mu.Unlock()
	v.frames = append(v.frames, f)
	if f.GetStartOver() {
		v.rows = map[uint32]string{}
	}
	for _, r := range f.GetChangedRows() {
		var b strings.Builder
		for _, run := range r.GetLine().GetRuns() {
			b.WriteString(run.GetText())
		}
		v.rows[r.GetIndex()] = b.String()
	}
}

func (v *views) screen() string {
	v.mu.Lock()
	defer v.mu.Unlock()
	var lines []string
	for i := uint32(0); i < 10; i++ {
		lines = append(lines, v.rows[i])
	}
	return strings.Join(lines, "\n")
}

func (v *views) count() int {
	v.mu.Lock()
	defer v.mu.Unlock()
	return len(v.frames)
}

// attach puts a terminal on conn whose frames go to v through a pacer.
func attach(conn *keeper.Conn, v *views) (*Terminal, *Pacer) {
	var p *Pacer
	var ready sync.WaitGroup
	ready.Add(1)
	t := Attach(conn, KeeperInfo(conn), Config{
		Name: "test",
		OnChange: func() {
			ready.Wait()
			p.Changed()
		},
		OnExit: func(code int, signal string) {
			v.mu.Lock()
			v.exit = &[2]any{code, signal}
			v.mu.Unlock()
		},
		OnLost: func(takenOver bool, _ error) {
			v.mu.Lock()
			v.lost = &takenOver
			v.mu.Unlock()
		},
	})
	p = NewPacer(t, 7, v.send)
	ready.Done()
	return t, p
}

// ackAll stands for views that apply every frame at once.
func ackAll(v *views, p *Pacer) {
	v.mu.Lock()
	n := len(v.frames)
	v.mu.Unlock()
	if n > 0 {
		p.Ack(uint64(n))
	}
}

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

func TestFramesShowTheProgramAndTheReplayAfterAReattach(t *testing.T) {
	dir := shortDir(t)
	conn := startKeeper(t, dir, "f1", []string{"/bin/sh"})
	v := newViews()
	term, p := attach(conn, v)
	_ = conn
	term.Input(&pb.TerminalInput{Kind: &pb.TerminalInput_Text{Text: "echo first-$((40+2))\n"}})
	waitFor(t, "the echo on the screen", func() bool { ackAll(v, p); return strings.Contains(v.screen(), "first-42") })
	if f := v.frames[0]; !f.GetStartOver() || f.GetTerminalId() != 7 || f.GetSeq() != 1 || f.GetColumns() != 40 {
		t.Fatalf("first frame = start_over %v, id %d, seq %d, columns %d", f.GetStartOver(), f.GetTerminalId(), f.GetSeq(), f.GetColumns())
	}
	p.Stop()
	term.Detach()

	// Attached again, the replay rebuilds the screen.
	again, err := keeper.Dial(keeper.SocketPath(dir, "f1"))
	if err != nil {
		t.Fatal(err)
	}
	v2 := newViews()
	term2, p2 := attach(again, v2)
	defer term2.Close()
	waitFor(t, "the replayed screen", func() bool { ackAll(v2, p2); return strings.Contains(v2.screen(), "first-42") })
}

func TestATerminalTakenOverIsLostNotEnded(t *testing.T) {
	dir := shortDir(t)
	conn := startKeeper(t, dir, "l1", []string{"/bin/sh"})
	v := newViews()
	_, p := attach(conn, v)
	defer p.Stop()
	other, err := keeper.Dial(keeper.SocketPath(dir, "l1"))
	if err != nil {
		t.Fatal(err)
	}
	defer other.Hangup()
	waitFor(t, "the loss", func() bool { v.mu.Lock(); defer v.mu.Unlock(); return v.lost != nil })
	v.mu.Lock()
	takenOver, exit := *v.lost, v.exit
	v.mu.Unlock()
	if !takenOver || exit != nil {
		t.Fatalf("taken over = %v, exit = %v; want a takeover and no exit", takenOver, exit)
	}
}

func TestPacingHoldsAtTwoUnappliedFrames(t *testing.T) {
	dir := shortDir(t)
	conn := startKeeper(t, dir, "p1", []string{"/bin/sh", "-c", "i=0; while [ $i -lt 400 ]; do echo line $i; i=$((i+1)); sleep 0.005; done; sleep 30"})
	v := newViews()
	term, p := attach(conn, v)
	defer term.Close()
	defer p.Stop()
	waitFor(t, "two frames", func() bool { return v.count() >= 2 })
	// No ack: the output goes on, the frames do not.
	time.Sleep(300 * time.Millisecond)
	if n := v.count(); n != 2 {
		t.Fatalf("%d frames sent without an ack, want 2", n)
	}
	p.Ack(1)
	waitFor(t, "a third frame after the ack", func() bool { return v.count() == 3 })
	waitFor(t, "the last line", func() bool { ackAll(v, p); return strings.Contains(v.screen(), "line 399") })
}

func TestPrepare(t *testing.T) {
	env := []string{"PATH=/usr/bin:/bin", "LANG=C", "TERM=dumb", "TERM_PROGRAM=Other", "SHELL=/bin/sh"}
	prog, err := Prepare(Launch{Env: env, TermProgram: "sdTerm", Extra: map[string]string{"FOO": "bar"}})
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(prog.Argv[0], "-") || prog.Path == "" {
		t.Fatalf("a login shell runs as -<name>: path %q, argv %q", prog.Path, prog.Argv)
	}
	home, _ := os.UserHomeDir()
	if prog.Dir != home {
		t.Fatalf("dir = %q, want home %q", prog.Dir, home)
	}
	for _, want := range []string{"TERM=xterm-256color", "COLORTERM=truecolor", "TERM_PROGRAM=sdTerm", "LANG=C.UTF-8", "FOO=bar"} {
		if !slices.Contains(prog.Env, want) {
			t.Fatalf("env lacks %s: %q", want, prog.Env)
		}
	}
	for _, gone := range []string{"TERM=dumb", "TERM_PROGRAM=Other", "LANG=C"} {
		if slices.Contains(prog.Env, gone) {
			t.Fatalf("env still has %s", gone)
		}
	}
	cmd, err := Prepare(Launch{Argv: []string{"sh", "-c", "true"}, Dir: "/tmp", Env: env})
	if err != nil || cmd.Path != "/bin/sh" && cmd.Path != "/usr/bin/sh" {
		t.Fatalf("command: %+v, %v", cmd, err)
	}
	if _, err := Prepare(Launch{Argv: []string{"no-such-program-anywhere"}, Env: env}); err == nil {
		t.Fatal("a program not on PATH was prepared")
	}
}
