// ends_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-12-13
//
// Purpose: a shell another device closed, opened again from a pane that held it (ends.go,
// engine/Docs/KEEPER.md §7): on a host and on this Mac, the pane is told it is gone with how its keeper
// ended — closed, by which device — and a host's connection log says so too; and on a host that
// refuses this device's login, the listing key finds it gone (goneWithoutLogin), or still running. Kennt, 2026-10-26:
// the Mac closed two shells, and the iPads' tabs said only that their programs had ended.

//go:build unix

package bus

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"os"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/keeper"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshtest"
	"golang.org/x/crypto/ssh/knownhosts"
	"time"
)

func TestAShellClosedOnAHostIsGoneWithWhoClosedIt(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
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
	_, keepers := testKeepers(t) // this Mac's keepers' folder (SDTERM_TEST_KEEPERS); hung up when the test ends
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
	// Closed is said as the hangup is sent, not when the keeper has gone; adopted before it went, it was
	// attached and ended there — the test failed so under load (2026-10-29). The keeper is gone once its
	// program no longer runs in the folder's listing.
	deadline := time.Now().Add(5 * time.Second)
	for keeperIn(keeper.List(keepers), opened.GetKeeperId()) {
		if time.Now().After(deadline) {
			t.Fatal("the closed shell's keeper did not go")
		}
		time.Sleep(10 * time.Millisecond)
	}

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

// A host that refuses this device's login — its device key is not there, and the host takes no
// password — still lets its listing key list the shells: a pane for a shell closed there is told
// it is gone, with who closed it, instead of failing to connect at every launch (the M5 iPad's tab
// of a closed CalidaLab shell, 2026-10-25); a pane for one still running fails as before, its log
// saying the shell still runs.
func TestARefusedLoginAsksTheListingKeyWhetherTheShellIsGone(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	first := newApp(t)
	first.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	first.listing, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&first.device.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}, Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	keepers := hostKeepers(t, "test-build")
	first.startWithSSHAndKeepers(box, box, keepers, "test-build")
	first.signs()
	// The other device's listing key, synced to this one, goes on the host beside this one's.
	otherListing, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	otherPub, _ := ssh.NewPublicKey(&otherListing.PublicKey)
	otherLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(otherPub))) + " SpectaShell listing on the other"
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetListingKeys{SetListingKeys: &cpb.SetListingKeys{Keys: []string{otherLine}}}})
	os.WriteFile(first.knownHosts, []byte(knownhosts.Line([]string{knownhosts.Normalize(box.Addr)},
		box.HostKeys[0].PublicKey())+"\n"), 0o600)
	open := func(a *app, id uint64, adopt, boot string) {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
			Terminal:    &pb.TerminalOpen{TerminalId: id, Columns: 60, Rows: 20, Adopt: adopt},
			Destination: &cpb.Destination{Host: "box", Keeper: true}, HostBoot: boot}}})
	}
	open(first, 1, "", "")
	closed := first.find("Opened 1", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	open(first, 2, "", "")
	running := first.find("Opened 2", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 2 }).GetOpened()
	waitListingLine(t, box.Home, otherPub)
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	first.find("Closed 1", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })

	// The other device: no key the host takes, only its listing key; the host's key known.
	second := newApp(t)
	second.listing = otherListing
	second.startWithSSHAndKeepers(box, box, keepers, "test-build")
	second.signs()
	known, _ := os.ReadFile(first.knownHosts)
	os.WriteFile(second.knownHosts, known, 0o600)

	open(second, 1, closed.GetKeeperId(), closed.GetHostBoot())
	gone := second.find("KeeperGone", func(m *cpb.CoreToApp) bool { return m.GetKeeperGone().GetTerminalId() == 1 }).GetKeeperGone()
	if end := gone.GetEnd(); gone.GetHostRestarted() || end.GetHow() != cpb.KeeperEnd_HOW_CLOSED || end.GetBy() != "Test Mac" {
		t.Fatalf("KeeperGone = %v", gone)
	}
	failed := second.find("open_failed 1", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 1 && m.GetEvent().GetOpenFailed() != ""
	})
	if !strings.Contains(failed.GetEvent().GetOpenFailed(), "no longer on the host") {
		t.Fatalf("open_failed = %q", failed.GetEvent().GetOpenFailed())
	}
	toldInOrder(t, second.progress(1)[0], "did not let this device log in", "with the listing key",
		"no longer on the host: it was closed by Test Mac")

	// Still running: the login's refusal stands, and the log says the shell runs on.
	open(second, 2, running.GetKeeperId(), running.GetHostBoot())
	failed = second.find("open_failed 2", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 2 && m.GetEvent().GetOpenFailed() != ""
	})
	if !strings.Contains(failed.GetEvent().GetOpenFailed(), "did not let this device log in") {
		t.Fatalf("open_failed = %q", failed.GetEvent().GetOpenFailed())
	}
	for _, m := range second.messages {
		if m.GetKeeperGone().GetTerminalId() == 2 {
			t.Fatal("a running shell was told gone")
		}
	}
	told := false
	for _, p := range second.progress(2)[0] {
		told = told || strings.Contains(p.GetLine(), "still runs there")
	}
	if !told {
		t.Fatal("the log did not say the shell still runs")
	}
}

// A keeper a signal ended says which, to the app and in the connection's log (KEEPER.md §7,
// 2026-10-29): before, it went without a word and was found lost.
func TestAKeeperEndedByASignalIsToldSo(t *testing.T) {
	end := &keeper.End{How: keeper.EndSignalled, Signal: "SIGTERM"}
	if got := keeperEnd(end); got.GetHow() != cpb.KeeperEnd_HOW_SIGNALLED || got.GetKeeperSignal() != "SIGTERM" {
		t.Fatalf("keeperEnd = %v", got)
	}
	if got := endSentence(end); got != "its keeper was ended by SIGTERM" {
		t.Fatalf("endSentence = %q", got)
	}
}
