// ends_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-26
//
// Purpose: a shell another device closed, opened again from a pane that held it (ends.go,
// Docs/KEEPER.md §7): on a host and on this Mac, the pane is told it is gone with how its keeper
// ended — closed, by which device — and a host's connection log says so too. Kennt, 2026-10-26:
// the Mac closed two shells, and the iPads' tabs said only that their programs had ended.

//go:build unix

package bus

import (
	"os"
	"strings"
	"testing"

	cpb "github.com/kennss/sdTerm/core/gen/sdterm/core/v1"
	"github.com/kennss/sdTerm/core/internal/sshtest"
	pb "github.com/kennss/sdTerm/engine/gen/terminal/v1"
)

func TestAShellClosedOnAHostIsGoneWithWhoClosedIt(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SDTERM_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20, RestorationId: "pane-1"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	opened := a.find("Opened 1", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()

	// This device closes it; a pane that held it opens it again.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed 1", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 2, Adopt: opened.GetKeeperId()},
		Destination: &cpb.Destination{Host: "box", Keeper: true}, HostBoot: opened.GetHostBoot()}}})
	gone := a.find("KeeperGone", func(m *cpb.CoreToApp) bool { return m.GetKeeperGone().GetTerminalId() == 2 }).GetKeeperGone()
	end := gone.GetEnd()
	if gone.GetHostRestarted() || end.GetHow() != cpb.KeeperEnd_HOW_CLOSED || end.GetBy() != "Test Mac" ||
		end.GetById() != "test-mac-id" || end.GetEnded() == 0 || end.GetExited() {
		t.Fatalf("KeeperGone = %v", gone)
	}
	// The connection's log says it too.
	attempts := a.progress(2)
	told := false
	for _, p := range attempts[len(attempts)-1] {
		told = told || strings.Contains(p.GetLine(), "no longer on the host: it was closed by Test Mac at ")
	}
	if !told {
		t.Fatalf("the log did not say who closed it: %v", attempts)
	}
}

func TestAShellClosedOnThisMacIsGoneWithWhoClosedIt(t *testing.T) {
	testKeepers(t) // this Mac's keepers' folder (SDTERM_TEST_KEEPERS); hung up when the test ends
	a := newApp(t)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{
		AppName: "sdTerm", AppVersion: "0.0-test", KeeperPath: os.Args[0], KeepersFolder: "sdTerm-test",
		KeepersOverride: "SDTERM_TEST_KEEPERS", Build: "test", DeviceName: "Kennt's iPad", DeviceId: "ipad-id"}}})
	a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Persist: true, Columns: 60, Rows: 24}}})
	opened := a.find("Opened 1", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed 1", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })

	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 2, Adopt: opened.GetKeeperId(), Columns: 60, Rows: 24}}})
	gone := a.find("KeeperGone", func(m *cpb.CoreToApp) bool { return m.GetKeeperGone().GetTerminalId() == 2 }).GetKeeperGone()
	if end := gone.GetEnd(); end.GetHow() != cpb.KeeperEnd_HOW_CLOSED || end.GetBy() != "Kennt's iPad" ||
		end.GetById() != "ipad-id" {
		t.Fatalf("KeeperGone = %v", gone)
	}
	a.find("open_failed", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 2 && m.GetEvent().GetOpenFailed() != ""
	})
}
