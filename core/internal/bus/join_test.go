// join_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-12-13
//
// Purpose: joining a kept shell to watch (TerminalOpen.join, Docs/design/07-TEAMS.md §1), driven as
// the app drives it, on a host and on this Mac: the joined terminal watches — the shell's output on
// its screen, its own typing nowhere, who holds it told — and the one that holds it is not taken
// over; Take moves the keyboard; and closing a terminal that watches leaves the shell running.

//go:build unix

package bus

import (
	"os"
	"strings"
	"testing"
	"time"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/keeper"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// present is the last Present terminal id was told; nil before any.
func (a *app) present(id uint64) *pb.TerminalPresent {
	a.mu.Lock()
	defer a.mu.Unlock()
	var last *pb.TerminalPresent
	for _, m := range a.messages {
		if e := m.GetEvent(); e.GetTerminalId() == id && e.GetPresent() != nil {
			last = e.GetPresent()
		}
	}
	return last
}

// waitPresent waits up to 10 seconds until terminal id's last Present is one ok accepts.
func (a *app) waitPresent(id uint64, what string, ok func(*pb.TerminalPresent) bool) {
	a.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for p := a.present(id); p == nil || !ok(p); p = a.present(id) {
		if time.Now().After(deadline) {
			a.t.Fatalf("timed out waiting for %s; last Present %v%s", what, p, a.diagnosis())
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func (a *app) typeIn(id uint64, text string) {
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: id,
		Kind: &pb.TerminalInput_Text{Text: text}}}})
}

// lost says whether terminal id was told it was lost.
func (a *app) lost(id uint64) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	for _, m := range a.messages {
		if m.GetLost().GetTerminalId() == id {
			return true
		}
	}
	return false
}

// sharesAShell drives terminal 1, which holds a kept shell, and terminal 2, which joined it.
func sharesAShell(t *testing.T, a *app, keepers string) {
	t.Helper()
	a.waitPresent(2, "the joiner watching", func(p *pb.TerminalPresent) bool {
		return !p.GetHolding() && p.GetHolder().GetClientId() == "test-mac-id" && len(p.GetWatchers()) == 1
	})
	a.typeIn(1, "echo shared-$((2+2))\n")
	a.waitScreen(2, "shared-4")
	a.typeIn(2, "echo typed-$((3+3))\n")
	a.typeIn(1, "echo after-it\n")
	a.waitScreen(1, "after-it")
	if strings.Contains(a.screen(1), "typed-6") {
		t.Fatalf("a watcher typed into the shell:\n%s", a.screen(1))
	}

	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Take{Take: &pb.TerminalTake{TerminalId: 2}}})
	a.waitPresent(2, "the joiner holding", func(p *pb.TerminalPresent) bool { return p.GetHolding() })
	a.waitPresent(1, "the holder watching", func(p *pb.TerminalPresent) bool { return !p.GetHolding() })
	a.typeIn(2, "echo taken-$((4+4))\n")
	a.waitScreen(1, "taken-8")
	if a.lost(1) {
		t.Fatal("the holder was taken over")
	}

	// The one that watches now closes its pane: the shell runs on.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed 1", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })
	a.typeIn(2, "echo still-$((5+5))\n")
	a.waitScreen(2, "still-10")
	if list := keeper.List(keepers); len(list) != 1 || list[0].Exited {
		t.Fatalf("the shell after a watcher closed its pane: %+v", list)
	}
}

func TestAKeptShellOnAHostIsJoinedToWatch(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	opened := a.find("Opened 1", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()

	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 2, Columns: 60, Rows: 20, Adopt: opened.GetKeeperId(), Join: true},
		Destination: &cpb.Destination{Host: "box", Keeper: true}, HostBoot: opened.GetHostBoot()}}})
	a.find("Opened 2", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 2 })
	toldInOrder(t, a.progress(2)[0], "Joining keeper", "Joined: watching the shell")
	sharesAShell(t, a, runtimeDir)
}

func TestAKeptShellOnThisMacIsJoinedToWatch(t *testing.T) {
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{
		AppName: "sdTerm", AppVersion: "0.0-test", KeeperPath: os.Args[0], KeepersFolder: "sdTerm-test",
		KeepersOverride: "SDTERM_TEST_KEEPERS", Build: "test", DeviceName: "Test Mac", DeviceId: "test-mac-id"}}})
	a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Persist: true, Columns: 60, Rows: 24}}})
	opened := a.find("Opened 1", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 2, Adopt: opened.GetKeeperId(), Join: true, Columns: 60, Rows: 24}}})
	a.find("Opened 2", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 2 })
	sharesAShell(t, a, keepers)
}
