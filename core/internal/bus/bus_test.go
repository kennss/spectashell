// bus_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: SDCore's message layer driven as the app drives it, with real keepers (this test binary
// re-run as `keep`): Start answers Ready; a local shell opens and its frames show what it prints;
// a stopped core leaves the shell to its keeper, and the next core finds it in Ready.kept, attaches
// to it and gets its screen back; Close ends it. Also the LANG a local shell gets, and what of the
// app's environment it does not get; and this Mac's own shells listed (ListKept.here), as a host's
// are, for the Running section, with the last lines of their screens; and an ended shell removed,
// a running one not. A local shell's keeper runs its build's copy of the keeper program
// (Start.keeper_programs), not the app's own.

//go:build unix

package bus

import (
	"crypto/ecdsa"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"google.golang.org/protobuf/proto"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/host/hostboot"
	"github.com/kennss/spectashell-keeper/host/procs"
	"github.com/kennss/spectashell-keeper/keeper"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
)

// testKeepers makes a keepers' folder for the test, named by SDTERM_TEST_KEEPERS for the core's
// keeper.Place, with this test binary as the keeper program. When the test ends, failed or not,
// every keeper still in the folder is hung up before the folder is removed: a keeper outlives its
// core by design, and one left behind would run on with its socket gone, reachable by no one, for
// 24 hours after its program ended (2026-10-23: 46 of them had piled up from test runs).
func testKeepers(t *testing.T) (base, keepers string) {
	t.Helper()
	base, err := os.MkdirTemp("/tmp", "sdb")
	if err != nil {
		t.Fatal(err)
	}
	keepers = filepath.Join(base, "k")
	t.Setenv("SDTERM_TEST_KEEPERS", keepers)
	t.Setenv("SDTERM_KEEPER_HELPER", "1")
	// Registered before any core, so it runs after their Stop (cleanups run last first).
	t.Cleanup(func() {
		hangUpAll(t, keepers)
		os.RemoveAll(base)
	})
	return base, keepers
}

// hangUpAll ends every keeper in dir and waits for each to remove its description.
func hangUpAll(t *testing.T, dir string) {
	for _, d := range keeper.List(dir) {
		if c, err := keeper.Dial(keeper.SocketPath(dir, d.KeeperID)); err == nil {
			c.Hangup(keeper.Who{})
		}
	}
	deadline := time.Now().Add(5 * time.Second)
	for len(keeper.List(dir)) != 0 {
		if time.Now().After(deadline) {
			t.Errorf("keepers still running after Hangup: %v", keeper.List(dir))
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestMain(m *testing.M) {
	if os.Getenv("SDTERM_KEEPER_HELPER") == "1" {
		os.Exit(keeper.Main())
	}
	// The test binary is this Mac's keeper program (Start.keeper_path): a console asked for by its
	// name (hostkeeper.Itself) runs it with these words.
	if len(os.Args) > 1 && os.Args[1] == "console-test" {
		fmt.Println("console ran with", strings.Join(os.Args[2:], " "))
		os.Exit(0)
	}
	os.Exit(m.Run())
}

// app stands for sdTerm's app: it records what the core sends and acknowledges every frame.
type app struct {
	t        *testing.T
	core     *Core
	mu       sync.Mutex
	messages []*cpb.CoreToApp
	rows     map[uint64]map[uint32]string
	// The device key and the listing key, when the test gives them (startWithSSHAndKeepers), and
	// the known_hosts file it made.
	device, listing *ecdsa.PrivateKey
	// teamHostsLater: startWithSSHAndKeepers does not say the teams' hosts (SetTeamHosts) at once.
	teamHostsLater bool
	knownHosts     string
	// deviceHome, when the test gives it, is this device's files' home (Start.device_home).
	deviceHome string
}

func newApp(t *testing.T) *app {
	a := &app{t: t, rows: map[uint64]map[uint32]string{}}
	a.core = New(a.receive)
	t.Cleanup(a.core.Stop)
	return a
}

func (a *app) receive(b []byte) {
	var m cpb.CoreToApp
	if err := proto.Unmarshal(b, &m); err != nil {
		a.t.Errorf("unreadable message: %v", err)
		return
	}
	a.mu.Lock()
	a.messages = append(a.messages, &m)
	if f := m.GetFrame(); f != nil {
		id := f.GetTerminalId()
		if f.GetStartOver() || a.rows[id] == nil {
			a.rows[id] = map[uint32]string{}
		}
		for _, r := range f.GetChangedRows() {
			var text strings.Builder
			for _, run := range r.GetLine().GetRuns() {
				text.WriteString(run.GetText())
			}
			a.rows[id][r.GetIndex()] = text.String()
		}
		seq := f.GetSeq()
		a.mu.Unlock()
		// Acknowledged from another goroutine, as the app's main actor would.
		go a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Ack{Ack: &pb.TerminalAck{TerminalId: id, Seq: seq}}})
		return
	}
	a.mu.Unlock()
}

func (a *app) send(m *cpb.AppToCore) {
	b, err := proto.Marshal(m)
	if err != nil {
		a.t.Fatal(err)
	}
	a.core.Send(b)
}

func (a *app) screen(id uint64) string {
	a.mu.Lock()
	defer a.mu.Unlock()
	var out []string
	for i := uint32(0); i < 24; i++ {
		out = append(out, a.rows[id][i])
	}
	return strings.Join(out, "\n")
}

// diagnosis says what the core had sent, but frames, and the keepers in the test's folder, for a
// wait that timed out: the wait alone said only what did not come.
func (a *app) diagnosis() string {
	var b strings.Builder
	a.mu.Lock()
	var said []string
	for _, m := range a.messages {
		if m.GetFrame() != nil {
			continue
		}
		s := fmt.Sprint(m)
		if len(s) > 300 {
			s = s[:300] + "…"
		}
		said = append(said, s)
	}
	a.mu.Unlock()
	if len(said) > 40 {
		fmt.Fprintf(&b, "\n(%d earlier messages left out)", len(said)-40)
		said = said[len(said)-40:]
	}
	b.WriteString("\nthe core sent, but frames:")
	for _, s := range said {
		b.WriteString("\n  " + s)
	}
	if dir := os.Getenv("SDTERM_TEST_KEEPERS"); dir != "" {
		fmt.Fprintf(&b, "\nkeepers in %s:", dir)
		for _, d := range keeper.List(dir) {
			fmt.Fprintf(&b, "\n  %s pid %d running %q", d.KeeperID, d.KeeperPID, procs.Executable(d.KeeperPID))
		}
	}
	return b.String()
}

// find returns the first message that ok accepts, waiting up to 10 seconds.
func (a *app) find(what string, ok func(*cpb.CoreToApp) bool) *cpb.CoreToApp {
	a.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		a.mu.Lock()
		for _, m := range a.messages {
			if ok(m) {
				a.mu.Unlock()
				return m
			}
		}
		a.mu.Unlock()
		if time.Now().After(deadline) {
			a.t.Fatalf("timed out waiting for %s%s", what, a.diagnosis())
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func (a *app) waitScreen(id uint64, text string) {
	a.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for !strings.Contains(a.screen(id), text) {
		if time.Now().After(deadline) {
			a.t.Fatalf("timed out waiting for %q on the screen:\n%s%s", text, a.screen(id), a.diagnosis())
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func (a *app) start(keepers, crash string) *cpb.Ready {
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{
		AppName: "sdTerm", AppVersion: "0.0-test", KeeperPath: os.Args[0], KeepersFolder: "sdTerm-test",
		KeepersOverride: "SDTERM_TEST_KEEPERS", PreferredLanguages: []string{"en-KR"}, Build: "test",
		CrashFile: crash,
	}}})
	return a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil }).GetReady()
}

func TestALocalShellOutlivesTheCoreAndComesBack(t *testing.T) {
	base, keepers := testKeepers(t)
	crash := filepath.Join(base, "crash.log")

	first := newApp(t)
	if ready := first.start(keepers, crash); ready.GetLocalUnavailable() != "" || len(ready.GetKept()) != 0 {
		t.Fatalf("Ready = %v", ready)
	}
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Persist: true, RestorationId: "window-1", Columns: 60, Rows: 24}}})
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "printf '\\033]0;my-title\\007'; echo \"term=$TERM program=$TERM_PROGRAM lang=$LANG\"\n"}}}})
	first.waitScreen(1, "term=xterm-256color program=sdTerm lang=en_US.UTF-8")
	opened := first.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	first.find("what runs in the shell", func(m *cpb.CoreToApp) bool {
		info := m.GetEvent().GetInfo()
		return info != nil && info.GetProgram() != "" && info.GetProgramPid() != 0
	})
	if len(opened.GetKeeperId()) != 16 {
		t.Fatalf("Opened = %v, want the keeper's 16-character id", opened)
	}
	first.find("the title event", func(m *cpb.CoreToApp) bool { return m.GetEvent().GetTitle() == "my-title" })
	first.core.Stop()

	// A new core finds the shell, attaches to it, and gets its screen back.
	second := newApp(t)
	ready := second.start(keepers, crash)
	if len(ready.GetKept()) != 1 || ready.GetKept()[0].GetKeeperId() != opened.GetKeeperId() ||
		ready.GetKept()[0].GetRestorationId() != "window-1" || ready.GetKept()[0].GetTitle() != "my-title" {
		t.Fatalf("kept = %v", ready.GetKept())
	}
	second.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 5, Adopt: ready.GetKept()[0].GetKeeperId()}}})
	second.waitScreen(5, "program=sdTerm")
	second.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 5,
		Kind: &pb.TerminalInput_Text{Text: "echo back-again\n"}}}})
	second.waitScreen(5, "back-again")

	// Close ends it: the program, the keeper, its description.
	second.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 5}}})
	second.find("Closed", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 5 })
	deadline := time.Now().Add(5 * time.Second)
	for len(keeper.List(keepers)) != 0 {
		if time.Now().After(deadline) {
			t.Fatalf("the keeper is still listed after Close: %v", keeper.List(keepers))
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// A local shell's keeper runs the copy of the keeper program made for its build, not the app's: an
// update deletes the old app, and a keeper whose program is gone loses its shells' protected
// folders (keeperprogram, 02-CONNECTIONS.md §1).
func TestALocalShellsKeeperRunsItsBuildsCopyOfTheProgram(t *testing.T) {
	base, keepers := testKeepers(t)
	programs := filepath.Join(base, "programs")
	a := newApp(t)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{
		AppName: "sdTerm", AppVersion: "0.0-test", KeeperPath: os.Args[0], KeeperPrograms: programs,
		KeepersFolder: "sdTerm-test", KeepersOverride: "SDTERM_TEST_KEEPERS", Build: "test",
	}}})
	if ready := a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil }).GetReady(); ready.GetLocalUnavailable() != "" {
		t.Fatalf("Ready = %v", ready)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Columns: 60, Rows: 24}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo started\n"}}}})
	a.waitScreen(1, "started")
	kept := keeper.List(keepers)
	if len(kept) != 1 {
		t.Fatalf("keepers = %v, want the shell's", kept)
	}
	want := filepath.Join(programs, "test", filepath.Base(os.Args[0]))
	if got := procs.Executable(kept[0].KeeperPID); got != want {
		t.Fatalf("the keeper runs %s, want its build's copy %s", got, want)
	}
}

// Triggers changed while a terminal runs apply at once (the user edited them in Settings); a
// pattern RE2 cannot read is refused, the terminal keeping the triggers it had; and a pattern is
// checked before the app keeps it.
func TestTriggersChangeWhileATerminalRuns(t *testing.T) {
	base, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, filepath.Join(base, "crash.log"))
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Columns: 60, Rows: 24}}})
	set := func(pattern string) {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Triggers{Triggers: &pb.TerminalTriggers{TerminalId: 1,
			Triggers: []*pb.TerminalTrigger{{Id: "boom", Pattern: pattern, Highlight: true, Notify: true}}}}})
	}
	set(`boom-[0-9]+`)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo boom-$((40+2))\n"}}}})
	a.find("triggered", func(m *cpb.CoreToApp) bool {
		tr := m.GetEvent().GetTriggered()
		return tr != nil && tr.GetId() == "boom" && tr.GetLine() == "boom-42"
	})

	set(`boom-(`)
	a.find("the refused pattern logged", func(m *cpb.CoreToApp) bool {
		return m.GetLog().GetLevel() == cpb.Log_LEVEL_ERROR && strings.Contains(m.GetLog().GetMessage(), `trigger "boom"`)
	})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo boom-$((6+1))\n"}}}})
	a.find("the trigger it had still matching", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTriggered().GetLine() == "boom-7"
	})

	for i, pattern := range []string{`CUDA out of memory|torch\.OutOfMemoryError`, `(`} {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_CheckPattern{CheckPattern: &cpb.CheckPattern{
			RequestId: uint64(i + 1), Pattern: pattern}}})
		checked := a.find("PatternChecked", func(m *cpb.CoreToApp) bool {
			return m.GetPatternChecked() != nil && m.GetPatternChecked().GetRequestId() == uint64(i+1)
		}).GetPatternChecked()
		if (checked.GetError() == "") != (i == 0) {
			t.Fatalf("%q checked: %q", pattern, checked.GetError())
		}
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })
}

func TestAnOpenThatCannotStartSaysWhy(t *testing.T) {
	testKeepers(t)
	a := newApp(t)
	a.start("", "")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 2, Argv: []string{"no-such-program-anywhere"}}}})
	m := a.find("open_failed", func(m *cpb.CoreToApp) bool { return m.GetEvent().GetOpenFailed() != "" })
	if !strings.Contains(m.GetEvent().GetOpenFailed(), "not found") {
		t.Fatalf("open_failed = %q", m.GetEvent().GetOpenFailed())
	}
}

func TestShellEnvironment(t *testing.T) {
	old := localeDir
	localeDir = t.TempDir()
	t.Cleanup(func() { localeDir = old })
	for _, name := range []string{"en_US.UTF-8", "en_GB.UTF-8", "ko_KR.UTF-8", "de_DE.UTF-8", "pt_BR.UTF-8", "pt_PT.UTF-8"} {
		if err := os.Mkdir(filepath.Join(localeDir, name), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	cases := []struct {
		preferred []string
		want      string
	}{
		{[]string{"en-KR", "ko-KR"}, "en_US.UTF-8"}, // the language outranks the region
		{[]string{"ko-KR"}, "ko_KR.UTF-8"},
		{[]string{"en-GB"}, "en_GB.UTF-8"},
		{[]string{"de-AT"}, "de_DE.UTF-8"},
		{[]string{"pt-AO"}, "pt_PT.UTF-8"},
		{[]string{"xx-YY", "ko"}, "ko_KR.UTF-8"},
		{nil, "en_US.UTF-8"},
	}
	for _, c := range cases {
		if got := pickLocale(c.preferred); got != c.want {
			t.Errorf("pickLocale(%q) = %s, want %s", c.preferred, got, c.want)
		}
	}
	// What the shell keeps of the rest is the engine's to say (termhost.TerminalEnv).
	env := shellEnv([]string{"HOME=/Users/x", "PATH=/usr/bin"}, []string{"ko-KR"})
	want := []string{"HOME=/Users/x", "PATH=/usr/bin", "LANG=ko_KR.UTF-8"}
	if !slices.Equal(env, want) {
		t.Fatalf("shellEnv = %q, want %q", env, want)
	}
	// A locale the app already has is kept.
	if env := shellEnv([]string{"LC_ALL=fr_FR.UTF-8"}, []string{"ko-KR"}); !slices.Equal(env, []string{"LC_ALL=fr_FR.UTF-8"}) {
		t.Fatalf("shellEnv with a locale = %q", env)
	}
}

// The environment Start gives is the core's, not the process's: an app that changes its own after
// the core was loaded (DemoMode.prepare: another keepers' folder, no SSH agent) is heard. Linked as
// a C archive, Go took its copy of the process's environment before the app's code ran, so a demo
// listed its user's own shells and offered their agent (2026-11-20).
func TestTheEnvironmentIsTheOneStartGives(t *testing.T) {
	base, keepers := testKeepers(t)
	t.Setenv("SSH_AUTH_SOCK", filepath.Join(base, "the-users-agent.sock"))
	demo := filepath.Join(base, "demo")
	var env []string
	for _, kv := range os.Environ() {
		if k, _, _ := strings.Cut(kv, "="); k != "SDTERM_TEST_KEEPERS" && k != "SSH_AUTH_SOCK" {
			env = append(env, kv)
		}
	}
	env = append(env, "SDTERM_TEST_KEEPERS="+demo)

	a := newApp(t)
	t.Cleanup(func() { hangUpAll(t, demo) })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{
		AppName: "sdTerm", AppVersion: "0.0-test", KeeperPath: os.Args[0], KeepersFolder: "sdTerm-test",
		KeepersOverride: "SDTERM_TEST_KEEPERS", Build: "test", Environment: env}}})
	a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Persist: true, Columns: 160, Rows: 24}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo \"agent=[$SSH_AUTH_SOCK] keepers=$SDTERM_TEST_KEEPERS\"\n"}}}})
	a.waitScreen(1, "agent=[] keepers="+demo)
	if here, there := keeper.List(demo), keeper.List(keepers); len(here) != 1 || len(there) != 0 {
		t.Fatalf("keepers: %d in Start's folder, %d in the process's; want 1 and 0", len(here), len(there))
	}
}

// A program that printed once and waits (a server) shows what it printed after every attach, not
// only the first.
func TestAQuietProgramsScreenComesBackEveryTime(t *testing.T) {
	_, keepers := testKeepers(t)
	first := newApp(t)
	first.start(keepers, "")
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh", "-c", "echo serving-once; sleep 60"}, Persist: true, Columns: 69, Rows: 31}}})
	first.waitScreen(1, "serving-once")
	first.core.Stop()
	for round := 2; round <= 3; round++ {
		next := newApp(t)
		ready := next.start(keepers, "")
		if len(ready.GetKept()) != 1 {
			t.Fatalf("round %d: kept = %v", round, ready.GetKept())
		}
		id := uint64(round * 10)
		next.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
			TerminalId: id, Adopt: ready.GetKept()[0].GetKeeperId()}}})
		next.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Resize{Resize: &pb.TerminalResize{TerminalId: id, Columns: 70, Rows: 33}}})
		next.waitScreen(id, "serving-once")
		next.core.Stop()
	}
}

func TestThisMacsOwnShellsAreListed(t *testing.T) {
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, "")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Persist: true, Columns: 60, Rows: 24}}})
	opened := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo listed-$((2*3))\n"}}}})
	a.waitScreen(1, "listed-6")

	// Listed from the keepers' folder, no host and no login: with what runs there, who holds it, and
	// this Mac's boot in the form its keeper program gives a host's, so one shell is one shell.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: 7, Here: true}}})
	kept := a.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == 7 }).GetKeptOnHost()
	home, _ := os.UserHomeDir()
	if kept.GetError() != "" || len(kept.GetKept()) != 1 || kept.GetHostBoot() != hostboot.ID() || kept.GetHostBoot() == "" ||
		kept.GetHostHome() != home {
		t.Fatalf("KeptOnHost = %v", kept)
	}
	if k := kept.GetKept()[0]; k.GetKeeperId() != opened.GetKeeperId() || k.GetProgram() == "" || !k.GetAttached() ||
		k.GetStarted() == 0 || k.GetExited() {
		t.Fatalf("kept = %v", k)
	}

	// With the last lines of its screen, which its keeper writes into its description every few seconds.
	deadline := time.Now().Add(5 * time.Second)
	for id := uint64(100); ; id++ {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: id, Here: true}}})
		kept := a.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == id }).GetKeptOnHost()
		if preview := kept.GetKept()[0].GetPreview(); slices.ContainsFunc(preview, func(l string) bool { return l == "listed-6" }) {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("no preview with the echo: %q", kept.GetKept()[0].GetPreview())
		}
		time.Sleep(100 * time.Millisecond)
	}

	// With what its program says it is doing: a program in front that waits for the user is listed so, with why.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "sh -c \"printf '\\033]7501;state=blocked:id=t:kind=permission\\007'; read x\"\n"}}}})
	deadline = time.Now().Add(5 * time.Second)
	for id := uint64(200); ; id++ {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: id, Here: true}}})
		kept := a.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == id }).GetKeptOnHost()
		if k := kept.GetKept()[0]; k.GetStatus() == "blocked" && k.GetStatusKind() == "permission" {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("not listed as waiting: %v", kept.GetKept()[0])
		}
		time.Sleep(100 * time.Millisecond)
	}
	// Answered, the program ends, so the shell is closed at its prompt as the other tests close theirs.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "\n"}}}})

	// A device without local shells answers so.
	b := newApp(t)
	b.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{AppName: "sdTerm"}}})
	b.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	b.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: 8, Here: true}}})
	none := b.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == 8 }).GetKeptOnHost()
	if none.GetError() == "" || len(none.GetKept()) != 0 {
		t.Fatalf("KeptOnHost without local shells = %v", none)
	}
}

func TestAnEndedShellIsRemovedAndARunningOneIsNot(t *testing.T) {
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, "")
	for id := uint64(1); id <= 2; id++ {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
			TerminalId: id, Argv: []string{"/bin/sh"}, Persist: true, Columns: 60, Rows: 24}}})
	}
	running := a.find("Opened 1", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened().GetKeeperId()
	ended := a.find("Opened 2", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 2 }).GetOpened().GetKeeperId()
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 2,
		Kind: &pb.TerminalInput_Text{Text: "exit 3\n"}}}})
	deadline := time.Now().Add(5 * time.Second)
	for !slices.ContainsFunc(keeper.List(keepers), func(d keeper.Description) bool { return d.KeeperID == ended && d.Exited }) {
		if time.Now().After(deadline) {
			t.Fatal("the shell did not end")
		}
		time.Sleep(10 * time.Millisecond)
	}
	remove := func(request uint64, id string) *cpb.KeptRemoved {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_RemoveKept{RemoveKept: &cpb.RemoveKept{RequestId: request, KeeperId: id,
			Here: true}}})
		return a.find("KeptRemoved", func(m *cpb.CoreToApp) bool { return m.GetKeptRemoved().GetRequestId() == request }).GetKeptRemoved()
	}
	// A shell that still runs stays.
	if got := remove(1, running); got.GetError() == "" {
		t.Fatal("a running shell was removed")
	}
	// The ended one goes, its keeper ended.
	if got := remove(2, ended); got.GetError() != "" {
		t.Fatalf("not removed: %s", got.GetError())
	}
	deadline = time.Now().Add(5 * time.Second)
	for slices.ContainsFunc(keeper.List(keepers), func(d keeper.Description) bool { return d.KeeperID == ended }) {
		if time.Now().After(deadline) {
			t.Fatal("the ended shell's keeper runs on")
		}
		time.Sleep(10 * time.Millisecond)
	}
	if !slices.ContainsFunc(keeper.List(keepers), func(d keeper.Description) bool { return d.KeeperID == running }) {
		t.Fatal("the running shell's keeper ended")
	}
}

// A device renamed tells keepers its new name from then on.
func TestARenamedDeviceIsTheHolderByItsNewName(t *testing.T) {
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, "")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetDeviceName{SetDeviceName: &cpb.SetDeviceName{Name: "Kennt's iPad Pro"}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Persist: true, Columns: 60, Rows: 24}}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	deadline := time.Now().Add(5 * time.Second)
	for {
		if list := keeper.List(keepers); len(list) == 1 && list[0].Meta.Client == "Kennt's iPad Pro" {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("the keeper's holder: %+v", keeper.List(keepers))
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// A shell started by an app that was itself started inside another program's session — a coding
// agent's (Claude Code marks its children with CLAUDE_CODE_CHILD_SESSION and stops saving their
// transcripts), another terminal's, a multiplexer's — starts from the user's login session, not
// from that program's: none of its variables reach the shell, which names sdTerm as its terminal
// (2026-10-27: Claude Code in a SpectaShell shell said "inherited CLAUDE_CODE_CHILD_SESSION
// marker", the app having been opened from a Claude Code session). A console on this Mac
// (Docs/design/02-CONNECTIONS.md §6): spectashell-keeper, as a program's first word, is the app's
// own keeper program, run in a keeper as a shell is.
func TestALocalProgramNamedSdtermKeeperIsTheAppsKeeperProgram(t *testing.T) {
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, filepath.Join(t.TempDir(), "crash.log"))
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"spectashell-keeper", "console-test", "/dev/cu.board"}, Columns: 80, Rows: 24}}})
	a.waitScreen(1, "console ran with /dev/cu.board")
}

func TestALocalShellInheritsNoOtherSessionsVariables(t *testing.T) {
	for k, v := range map[string]string{"CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDECODE": "1",
		"CLAUDE_CODE_SESSION_ID": "s", "TERM_PROGRAM": "iTerm.app", "TERM_PROGRAM_VERSION": "3.5",
		"ITERM_SESSION_ID": "w0t0p0", "TERM_SESSION_ID": "x", "TMUX": "/tmp/tmux-501/default,1,0",
		"TMUX_PANE": "%1", "STY": "1.pts-0", "CMUX_WORKSPACE_ID": "w", "LC_TERMINAL": "iTerm2"} {
		t.Setenv(k, v)
	}
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, filepath.Join(t.TempDir(), "crash.log"))
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Columns: 120, Rows: 24}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo \"[$CLAUDE_CODE_CHILD_SESSION$CLAUDECODE$CLAUDE_CODE_SESSION_ID" +
			"$ITERM_SESSION_ID$TERM_SESSION_ID$TMUX$TMUX_PANE$STY$CMUX_WORKSPACE_ID$LC_TERMINAL] " +
			"$TERM_PROGRAM $TERM_PROGRAM_VERSION home=${HOME:+set} path=${PATH:+set}\"\n"}}}})
	a.waitScreen(1, "[] sdTerm 0.0-test home=set path=set")
}
