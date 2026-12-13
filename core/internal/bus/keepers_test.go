// keepers_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: terminals in keepers on hosts (hosts.go, Docs/design/02-CONNECTIONS.md §3), driven as
// the app drives them against the test SSH server, whose commands run on this machine: the keeper
// is put on the host and a shell started in it; the network drops and the terminal connects again
// by itself, its screen back from the keeper; the host's kept shells are listed, and another
// terminal adopting one takes it over from the first, as another device does, the host it was
// opened from kept whoever adopts it, and the status its program reported (waiting for permission)
// comes with it; Close hangs the keeper up, and so does a Close while the link is lost, on a host
// whose login asks (as every one does from an iPhone); and a keeper to adopt that is gone is
// reported, with the host's restart; an ended shell is removed; the listing key lists a host with
// no one asked; and listing keys that arrive later go on a host connected to; and the keeper
// program gone from the host after the connection put it there is put back by the next pane's
// commands. How each connecting went is told as it goes (ConnectProgress), an attempt each. A
// terminal's arrangement reaches its keeper, and one given while its link is lost reaches it when
// the link is made again (2026-10-30), and the device that started a keeper is told whoever adopts it
// (2026-10-30). A terminal lost while the app is away, whose login needs the device key, connects
// again when the app is in front, not on its timer (2026-11-27).

//go:build unix

package bus

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/knownhosts"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"testing"
	"time"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/keeper"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/keepertest"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// hostKeepers builds the keeper for this machine as build, packed as the app carries it.
func hostKeepers(t *testing.T, build string) string { return keepertest.Keepers(t, build) }

// progress is what the core told of terminal id's connecting so far, split into its attempts.
func (a *app) progress(id uint64) [][]*cpb.ConnectProgress {
	a.mu.Lock()
	defer a.mu.Unlock()
	var attempts [][]*cpb.ConnectProgress
	for _, m := range a.messages {
		p := m.GetConnectProgress()
		if p == nil || p.GetTerminalId() != id {
			continue
		}
		if p.GetFirst() || len(attempts) == 0 {
			attempts = append(attempts, nil)
		}
		attempts[len(attempts)-1] = append(attempts[len(attempts)-1], p)
	}
	return attempts
}

// toldInOrder fails unless attempt's lines hold each of words, in order, its stages never going
// back, and it ends in the shell's stage.
func toldInOrder(t *testing.T, attempt []*cpb.ConnectProgress, words ...string) {
	t.Helper()
	var lines []string
	next := 0
	for i, p := range attempt {
		lines = append(lines, p.GetLine())
		if i > 0 && p.GetStage() < attempt[i-1].GetStage() {
			t.Fatalf("stage %v after %v: %q", p.GetStage(), attempt[i-1].GetStage(), lines)
		}
		if next < len(words) && strings.Contains(p.GetLine(), words[next]) {
			next++
		}
	}
	if next < len(words) || attempt[len(attempt)-1].GetStage() != cpb.ConnectProgress_STAGE_SHELL {
		t.Fatalf("the attempt told %q; missing %q", lines, words[next:])
	}
}

func TestAShellInAKeeperOnAHost(t *testing.T) {
	_, runtimeDir := testKeepers(t) // the host's keepers' folder; hung up when the test ends
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")

	open := &cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20, RestorationId: "pane-1", Origin: "host-a"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}}
	a.send(open)
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	opened := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	if !keeper.ValidID(opened.GetKeeperId()) || opened.GetHostBoot() == "" || opened.GetKeeperOrigin() != "host-a" ||
		opened.GetKeeperStartedById() != "test-mac-id" {
		t.Fatalf("Opened = %v", opened)
	}
	// With the user it logged in as: ~/.ssh/config's for box, where the destination named none.
	if opened.GetLoginUser() != "u" {
		t.Fatalf("logged in as %q", opened.GetLoginUser())
	}
	// How the connecting went was told as it went (02-CONNECTIONS.md §2): one attempt, the keeper put
	// on the host.
	attempts := a.progress(1)
	if len(attempts) != 1 {
		t.Fatalf("%d attempts told", len(attempts))
	}
	toldInOrder(t, attempts[0], "Connecting to", "presented its key", "No key is trusted", "Logging in",
		"Asking for", "Logged in", "Looking for spectashell-keeper test-build", "Put spectashell-keeper test-build",
		"Starting a shell in a new keeper", "Started keeper", "Attaching to keeper", "Attached")
	if list := keeper.List(runtimeDir); len(list) != 1 || list[0].KeeperID != opened.GetKeeperId() ||
		list[0].Build != "test-build" || list[0].Meta.RestorationID != "pane-1" || list[0].Meta.Origin != "host-a" {
		t.Fatalf("the host's keepers: %+v", list)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo kept-$((20+1)) $TERM_PROGRAM\n"}}}})
	a.waitScreen(1, "kept-21 sdTerm")

	// The network drops: the terminal is lost, connects again by itself, and its screen comes back.
	box.DropAll()
	a.find("Lost, reconnecting", func(m *cpb.CoreToApp) bool {
		return m.GetLost().GetTerminalId() == 1 && m.GetLost().GetReconnecting()
	})
	// Meanwhile another device holds the shell at its own size, and lets it go.
	asked := a.question(4, "the password again")
	other, err := keeper.Dial(keeper.SocketPath(runtimeDir, opened.GetKeeperId()))
	if err != nil {
		t.Fatal(err)
	}
	other.Resize(100, 30)
	other.Close()
	a.answer(asked.GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.find("Opened again", func(m *cpb.CoreToApp) bool {
		o := m.GetOpened()
		return o.GetTerminalId() == 1 && o.GetKeeperId() == opened.GetKeeperId() && o != opened
	})
	a.waitScreen(1, "kept-21 sdTerm")
	// Connecting again was an attempt of its own: the keeper found there, and attached to again.
	attempts = a.progress(1)
	if len(attempts) != 2 {
		t.Fatalf("%d attempts told", len(attempts))
	}
	toldInOrder(t, attempts[1], "Connecting to", "It is the key trusted", "Logged in",
		"Looking for spectashell-keeper test-build", "Finding this shell's keeper", "Attaching to keeper", "Attached")
	for _, p := range attempts[1] {
		if strings.Contains(p.GetLine(), "Put spectashell-keeper") || strings.Contains(p.GetLine(), "Starting a shell") {
			t.Fatalf("connecting again told %q", p.GetLine())
		}
	}
	// The shell is back at this pane's size, not the other device's: the pane does not say it again.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo size-$(stty size | tr ' ' x)\n"}}}})
	a.waitScreen(1, "size-20x60")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo after-$((3*3))\n"}}}})
	a.waitScreen(1, "after-9")

	// The host's kept shells, listed without taking any over.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: 9,
		Destination: &cpb.Destination{Host: "box"}}}})
	kept := a.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == 9 }).GetKeptOnHost()
	if kept.GetError() != "" || len(kept.GetKept()) != 1 || kept.GetKept()[0].GetKeeperId() != opened.GetKeeperId() ||
		kept.GetKept()[0].GetRestorationId() != "pane-1" || kept.GetKept()[0].GetOrigin() != "host-a" ||
		kept.GetHostBoot() != opened.GetHostBoot() {
		t.Fatalf("KeptOnHost = %v", kept)
	}
	// With the host's home, for the app to write its folders from ~ (an iPad's own home is not it).
	if kept.GetHostHome() != strings.TrimRight(box.Home, "/") || opened.GetHostHome() != kept.GetHostHome() {
		t.Fatalf("host home: listed %q, opened %q, want %q", kept.GetHostHome(), opened.GetHostHome(), box.Home)
	}
	// It says who holds it — this device, by the name and id Start gave — that it is attached, and since when.
	if k := kept.GetKept()[0]; k.GetHeldBy() != "Test Mac" || k.GetHeldById() != "test-mac-id" || !k.GetAttached() ||
		k.GetStarted() == 0 {
		t.Fatalf("held by %q, attached %v, started %d", k.GetHeldBy(), k.GetAttached(), k.GetStarted())
	}
	// Another device adopts it, through a host of its own: the first terminal is taken over, the shell carries
	// on in the second, and it is still the host it was opened from that the keeper names — two saved hosts of
	// one machine named one shell each after itself (2026-10-27).
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 5, Adopt: opened.GetKeeperId(), Origin: "host-b"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}, HostBoot: opened.GetHostBoot()}}})
	opened5 := a.find("Opened 5", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 5 }).GetOpened()
	if opened5.GetKeeperOrigin() != "host-a" || opened5.GetKeeperStartedById() != "test-mac-id" {
		t.Fatalf("adopted, the keeper's origin is %q, started by %q", opened5.GetKeeperOrigin(),
			opened5.GetKeeperStartedById())
	}
	a.find("terminal 1 taken over", func(m *cpb.CoreToApp) bool {
		return m.GetLost().GetTerminalId() == 1 && m.GetLost().GetTakenOver() && !m.GetLost().GetReconnecting()
	})
	a.waitScreen(5, "after-9")
	if list := keeper.List(runtimeDir); len(list) != 1 || list[0].Meta.Origin != "host-a" {
		t.Fatalf("adopted, the host's keepers: %+v", list)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed 1", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })

	// Close hangs the keeper up.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 5}}})
	a.find("Closed 5", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 5 })
	deadline := time.Now().Add(5 * time.Second)
	for len(keeper.List(runtimeDir)) != 0 {
		if time.Now().After(deadline) {
			t.Fatalf("the keeper runs on after Close: %+v", keeper.List(runtimeDir))
		}
		time.Sleep(10 * time.Millisecond)
	}

	// A keeper that is gone, seen last in another boot of the host.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 2, Adopt: "0123456789abcdef"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}, HostBoot: "an-earlier-boot"}}})
	gone := a.find("KeeperGone", func(m *cpb.CoreToApp) bool { return m.GetKeeperGone().GetTerminalId() == 2 })
	if !gone.GetKeeperGone().GetHostRestarted() {
		t.Fatalf("KeeperGone = %v, want the host's restart", gone)
	}
	failed := a.find("open_failed", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 2 && m.GetEvent().GetOpenFailed() != ""
	})
	// Its log ends saying why, in the words the pane shows.
	attempts = a.progress(2)
	last := attempts[len(attempts)-1]
	if line := last[len(last)-1].GetLine(); line != "Could not connect: "+failed.GetEvent().GetOpenFailed() {
		t.Fatalf("the attempt's last line: %q", line)
	}
}

// The keeper program gone from the host after this connection put it there — another device's app
// of another build removed its folder, or the user did — is put back by the next pane's command, on
// the same connection, and the pane opens: adopting a shell (list, attach) and starting one
// (start). The Mac's MacbookPro pane, 2026-10-25, failed instead with "spectashell-keeper: No such
// file or directory". A console on a host (Docs/design/02-CONNECTIONS.md §6): the terminal's
// program is given to the host's keeper, its first word spectashell-keeper meaning the keeper
// program there, wherever it was put. Until 2026-10-29 the program was left out and every keeper on
// a host ran the login shell. openKept opens terminal 1 in a new keeper on box, answering the first
// login's questions, and returns what Opened said.
func openKept(t *testing.T, a *app) *cpb.Opened {
	t.Helper()
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20, Origin: "host-a"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	return a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
}

// A shell whose program waits for permission (OSC 7501, as Claude Code reports it) is taken over by
// another device's terminal: that terminal is told the status after its replay, as found, not news
// (restored), so it is marked waiting there and not announced again.
func TestAShellTakenOverKeepsItsWaitingStatus(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	opened := openKept(t, a)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: `printf '\033]7501;state=blocked:kind=permission\007'; sleep 30` + "\n"}}}})
	if st := a.find("blocked on 1", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 1 && m.GetEvent().GetStatus().GetState() == "blocked"
	}).GetEvent().GetStatus(); st.GetRestored() {
		t.Fatalf("the status as it happened came restored: %v", st)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 5, Adopt: opened.GetKeeperId(), Origin: "host-a"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}, HostBoot: opened.GetHostBoot()}}})
	st := a.find("blocked on 5", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 5 && m.GetEvent().GetStatus().GetState() == "blocked"
	}).GetEvent().GetStatus()
	if !st.GetRestored() || st.GetKind() != "permission" {
		t.Fatalf("the adopting terminal's status: %v", st)
	}
}

// A terminal closed while its link is lost hangs its keeper up on a host whose login asks — a
// password here, the device key's Face ID on an iPhone: the host is reached again, asking. Until
// 2026-10-29 it was reached only if nothing had to be asked, and an iPhone's Close Tab left the
// shell running.
func TestAShellClosedWhileLostEndsOnAHostThatAsks(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	openKept(t, a)
	box.DropAll()
	a.find("Lost, reconnecting", func(m *cpb.CoreToApp) bool {
		return m.GetLost().GetTerminalId() == 1 && m.GetLost().GetReconnecting()
	})
	a.question(4, "connecting again asking for the password") // left unanswered: the user closes instead
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed 1", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })
	a.answer(a.question(5, "the password, to end the shell").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	deadline := time.Now().Add(10 * time.Second)
	for len(keeper.List(runtimeDir)) != 0 {
		if time.Now().After(deadline) {
			t.Fatalf("the shell closed while lost runs on: %+v", keeper.List(runtimeDir))
		}
		time.Sleep(20 * time.Millisecond)
	}
}

// A terminal's arrangement (SetArrangement, 05-WINDOWS.md §1) reaches its keeper's description;
// one given while the link is lost is told to the keeper when the terminal connects again, as the
// app gives it once, at the layout's save.
func TestAnArrangementReachesTheKeeperAlsoWhenGivenWhileLost(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	openKept(t, a)
	described := func(want string) {
		t.Helper()
		deadline := time.Now().Add(10 * time.Second)
		for {
			if list := keeper.List(runtimeDir); len(list) == 1 && list[0].Meta.Arrangement == want {
				return
			}
			if time.Now().After(deadline) {
				t.Fatalf("the keeper's arrangement is not %q: %+v", want, keeper.List(runtimeDir))
			}
			time.Sleep(20 * time.Millisecond)
		}
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetArrangement{SetArrangement: &cpb.SetArrangement{
		TerminalId: 1, Arrangement: `{"id":"desk-1"}`}}})
	described(`{"id":"desk-1"}`)

	box.DropAll()
	a.find("Lost, reconnecting", func(m *cpb.CoreToApp) bool {
		return m.GetLost().GetTerminalId() == 1 && m.GetLost().GetReconnecting()
	})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetArrangement{SetArrangement: &cpb.SetArrangement{
		TerminalId: 1, Arrangement: `{"id":"desk-2"}`}}})
	a.answer(a.question(4, "connecting again asking for the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	described(`{"id":"desk-2"}`)
}

func TestAProgramAsksTheHostsKeeperProgramByItsName(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20, Argv: []string{"spectashell-keeper", "version"}},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	a.waitScreen(1, "spectashell-keeper test-build")
}

// A host's serial ports, for the host editor (Docs/design/02-CONNECTIONS.md §6): listed by the
// keeper program there, put there first; what is plugged in is the host's own (here this Mac's), so
// only that the listing came back whole is checked.
func TestAHostsSerialPortsAreListedByItsKeeperProgram(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListSerialPorts{ListSerialPorts: &cpb.ListSerialPorts{
		RequestId: 7, Destination: &cpb.Destination{Host: "box"}}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	ports := a.find("SerialPorts", func(m *cpb.CoreToApp) bool { return m.GetSerialPorts().GetRequestId() == 7 }).GetSerialPorts()
	if ports.GetError() != "" {
		t.Fatalf("SerialPorts = %v", ports)
	}
	for _, p := range ports.GetPorts() {
		if !strings.HasPrefix(p.GetPath(), "/dev/") {
			t.Fatalf("a port %q", p.GetPath())
		}
	}
}

func TestAKeeperProgramGoneFromTheHostIsPutBack(t *testing.T) {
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
	program := filepath.Join(box.Home, ".local", "share", "spectashell", "test-build")

	// Gone; another pane adopts the shell.
	if err := os.RemoveAll(program); err != nil {
		t.Fatal(err)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 2, Adopt: opened.GetKeeperId()},
		Destination: &cpb.Destination{Host: "box", Keeper: true}, HostBoot: opened.GetHostBoot()}}})
	a.find("Opened 2", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 2 })
	if _, err := os.Stat(filepath.Join(program, "spectashell-keeper")); err != nil {
		t.Fatalf("the program was not put back: %v", err)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 2,
		Kind: &pb.TerminalInput_Text{Text: "echo adopted-$((40+2))\n"}}}})
	a.waitScreen(2, "adopted-42")

	// Gone again; another pane starts a shell of its own.
	if err := os.RemoveAll(program); err != nil {
		t.Fatal(err)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 3, Columns: 60, Rows: 20, RestorationId: "pane-3"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.find("Opened 3", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 3 })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 3,
		Kind: &pb.TerminalInput_Text{Text: "echo started-$((40+3))\n"}}}})
	a.waitScreen(3, "started-43")
	for _, id := range []uint64{2, 3} {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: id}}})
		a.find("Closed", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == id })
	}
}

// The listing key: a device logging in with a key puts its listing key on the host, and the other
// devices' synced to it (SetListingKeys), each restricted to listing the keepers; from then on another
// device of the user's lists the host with its own listing key alone — no one asked, no other key
// used — though it never logged in there itself.
func TestTheListingKeyListsAHostWithNoOneAsked(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	first := newApp(t)
	first.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	first.listing, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&first.device.PublicKey)
	// The host holds the device key (the user put it there), not the listing key yet.
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}, Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	keepers := hostKeepers(t, "test-build")
	first.startWithSSHAndKeepers(box, box, keepers, "test-build")
	deviceSigns := first.signs()
	// The other device's listing key, synced to this one.
	otherListing, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	otherPub, _ := ssh.NewPublicKey(&otherListing.PublicKey)
	otherLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(otherPub))) + " SpectaShell listing on the other"
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetListingKeys{SetListingKeys: &cpb.SetListingKeys{Keys: []string{otherLine}}}})
	// The host's key known, as iCloud brings it to every device.
	os.WriteFile(first.knownHosts, []byte(knownhosts.Line([]string{knownhosts.Normalize(box.Addr)},
		box.HostKeys[0].PublicKey())+"\n"), 0o600)

	// Quietly at first, the listing key not there: turned down, and not tried again in this run.
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: 1, Quiet: true,
		Destination: &cpb.Destination{Host: "box"}}}})
	if kept := first.find("KeptOnHost 1", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == 1 }).GetKeptOnHost(); kept.GetError() == "" {
		t.Fatalf("listed with no key the host takes: %v", kept)
	}
	host := "u@box:" + strconv.Itoa(box.Port()) // the hop's label: the config's alias
	first.core.mu.Lock()
	refused := first.core.listingRefused[host]
	first.core.mu.Unlock()
	if !refused {
		t.Fatalf("the listing key's refusal by %s was not remembered", host)
	}

	// A shell in a keeper there, the device key signing: the listing key goes on the host beside it.
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	opened := first.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo listed-$((6*7))\n"}}}})
	first.waitScreen(1, "listed-42")
	if deviceSigns.Load() == 0 {
		t.Fatal("the device key did not sign")
	}
	listingPub, _ := ssh.NewPublicKey(&first.listing.PublicKey)
	waitListingLine(t, box.Home, listingPub)
	waitListingLine(t, box.Home, otherPub)

	// The other device — its own device key, which the host does not hold, and its own listing key —
	// with the host's key known (iCloud syncs it): listed with its listing key, no question asked.
	second := newApp(t)
	second.listing = otherListing
	second.startWithSSHAndKeepers(box, box, keepers, "test-build")
	known, _ := os.ReadFile(first.knownHosts)
	os.WriteFile(second.knownHosts, known, 0o600)
	secondDeviceSigns := second.signs()
	// Not the first app's own connection: the second core has none, so this is a login of its own.
	deadline := time.Now().Add(5 * time.Second)
	for id := uint64(10); ; id++ {
		second.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: id, Quiet: true,
			Destination: &cpb.Destination{Host: "box"}}}})
		kept := second.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == id }).GetKeptOnHost()
		if kept.GetError() != "" {
			t.Fatalf("listing with the listing key: %v", kept.GetError())
		}
		if len(kept.GetKept()) != 1 || kept.GetKept()[0].GetKeeperId() != opened.GetKeeperId() ||
			kept.GetHostHome() != strings.TrimRight(box.Home, "/") || kept.GetHostBoot() == "" {
			t.Fatalf("KeptOnHost = %v", kept)
		}
		if slices.Contains(kept.GetKept()[0].GetPreview(), "listed-42") {
			break // its last lines too, once its keeper has written them
		}
		if time.Now().After(deadline) {
			t.Fatalf("no preview: %q", kept.GetKept()[0].GetPreview())
		}
		time.Sleep(100 * time.Millisecond)
	}
	if n := secondDeviceSigns.Load(); n != 0 {
		t.Fatalf("the device key signed %d times for a listing", n)
	}
	for _, m := range second.messages {
		if q := m.GetQuestion(); q != nil && q.GetSign() == nil {
			t.Fatalf("asked %v for a listing", q)
		}
	}
}

// A shell on a host whose login needs the device key, lost while the app is away: the owner cannot be
// asked then (iOS shows Face ID only over an app in front) and the app answers so. The terminal waits
// for the app to come to the front, rather than logging in to the host again on its timer to fail
// the same way, and connects again when it does — an iPhone locked with a keeper's pane open was
// woken by a network change and failed so at every attempt, each said to be cancelled (2026-11-27).
func TestAShellLostWhileTheAppIsAwayConnectsAgainWhenItIsInFront(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	a := newApp(t)
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}, Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	os.WriteFile(a.knownHosts, []byte(knownhosts.Line([]string{knownhosts.Normalize(box.Addr)},
		box.HostKeys[0].PublicKey())+"\n"), 0o600)
	front := func(f bool) {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetFront{SetFront: &cpb.SetFront{Front: f}}})
	}
	front(true)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.signWith(a.device, a.question(1, "the device key's signature"))
	opened := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()

	// The app goes away, and the connection drops meanwhile: the terminal connects again by itself,
	// and the app cannot ask its owner.
	front(false)
	box.DropAll()
	a.find("Lost, reconnecting", func(m *cpb.CoreToApp) bool {
		return m.GetLost().GetTerminalId() == 1 && m.GetLost().GetReconnecting()
	})
	asked := a.question(2, "the device key's signature, away")
	if asked.GetSign() == nil {
		t.Fatalf("second question = %v", asked)
	}
	a.answer(asked.GetId(), &cpb.Answer{Kind: &cpb.Answer_NotInFront{NotInFront: true}})
	a.find("waiting for the front", func(m *cpb.CoreToApp) bool {
		return m.GetLog().GetMessage() == "terminal 1: connecting again when the app is in front"
	})

	// The app comes forward: it says so and asks for a check, as AppModel.becameActive does, and the
	// terminal connects again at once, its owner asked then.
	front(true)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_CheckConnections{CheckConnections: &cpb.CheckConnections{}}})
	a.signWith(a.device, a.question(3, "the device key's signature, in front"))
	a.find("Opened again", func(m *cpb.CoreToApp) bool {
		o := m.GetOpened()
		return o.GetTerminalId() == 1 && o.GetKeeperId() == opened.GetKeeperId() && o != opened
	})
	// The attempt made while away said why it failed: not a login the user cancelled.
	attempts := a.progress(1)
	if len(attempts) != 3 {
		t.Fatalf("%d attempts told", len(attempts))
	}
	last := attempts[1][len(attempts[1])-1].GetLine()
	if last != "Could not connect: the app was not in front to ask for this device's key" {
		t.Fatalf("the attempt away ended with %q", last)
	}
}

// The listing keys of other devices that arrive after a key logged in to a host (iCloud brings
// them when it does, minutes after launch on the Mac) go on it over the connection already there,
// with no new login: the Mac's connection to a host outlived the keys' arrival, and the iPad's
// listing key never went on (2026-10-25).
func TestListingKeysThatArriveLaterGoOnAHostConnectedTo(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	a := newApp(t)
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	a.listing, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}, Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	signs := a.signs()
	os.WriteFile(a.knownHosts, []byte(knownhosts.Line([]string{knownhosts.Normalize(box.Addr)},
		box.HostKeys[0].PublicKey())+"\n"), 0o600)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	listingPub, _ := ssh.NewPublicKey(&a.listing.PublicKey)
	waitListingLine(t, box.Home, listingPub)
	logins := signs.Load()

	other, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	otherPub, _ := ssh.NewPublicKey(&other.PublicKey)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetListingKeys{SetListingKeys: &cpb.SetListingKeys{
		Keys: []string{strings.TrimSpace(string(ssh.MarshalAuthorizedKey(otherPub))) + " SpectaShell listing on the other"}}}})
	waitListingLine(t, box.Home, otherPub)
	if n := signs.Load(); n != logins {
		t.Fatalf("the device key signed %d more times: a new login, not the connection there", n-logins)
	}
}

// waitListingLine waits for key's restricted line in the authorized_keys of the host whose home
// is home: the core puts it there in the background after a login.
func waitListingLine(t *testing.T, home string, key ssh.PublicKey) {
	t.Helper()
	authorized := filepath.Join(home, ".ssh", "authorized_keys")
	blob := strings.Fields(string(ssh.MarshalAuthorizedKey(key)))[1]
	deadline := time.Now().Add(5 * time.Second)
	for {
		b, _ := os.ReadFile(authorized)
		if line := lineWith(string(b), blob); line != "" {
			if !strings.HasPrefix(line, `restrict,command="$HOME/.local/share/spectashell/current/spectashell-keeper list" `) {
				t.Fatalf("a listing key's line: %q", line)
			}
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("a listing key was not put on the host:\n%s", b)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// lineWith is the line of text holding field, or "".
func lineWith(text, field string) string {
	for _, line := range strings.Split(text, "\n") {
		if slices.Contains(strings.Fields(line), field) {
			return line
		}
	}
	return ""
}

// An ended shell on a host is removed: its keeper there ended, logging in as opening a shell does.
func TestAnEndedShellOnAHostIsRemoved(t *testing.T) {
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
	id := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened().GetKeeperId()
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "exit 0\n"}}}})
	deadline := time.Now().Add(5 * time.Second)
	for !slices.ContainsFunc(keeper.List(runtimeDir), func(d keeper.Description) bool { return d.KeeperID == id && d.Exited }) {
		if time.Now().After(deadline) {
			t.Fatal("the shell did not end")
		}
		time.Sleep(10 * time.Millisecond)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_RemoveKept{RemoveKept: &cpb.RemoveKept{RequestId: 5, KeeperId: id,
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	if got := a.find("KeptRemoved", func(m *cpb.CoreToApp) bool { return m.GetKeptRemoved().GetRequestId() == 5 }).GetKeptRemoved(); got.GetError() != "" {
		t.Fatalf("not removed: %s", got.GetError())
	}
	deadline = time.Now().Add(5 * time.Second)
	for len(keeper.List(runtimeDir)) != 0 {
		if time.Now().After(deadline) {
			t.Fatalf("the keeper runs on: %+v", keeper.List(runtimeDir))
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// A device's push registration is made on a host by its keeper program (Docs/design/08-PUSH.md
// §3.2): the host's signing key made there, only its public half printed; listed without keys;
// removed, its key id said for the device to remove at the relay.
func TestAPushRegistrationIsMadeOnTheHostByItsKeeperProgram(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	seal := make([]byte, 32)
	seal[0] = 9 // any 32 bytes are an X25519 public key
	input, _ := json.Marshal(map[string]any{"device_tag": "device-tag-1", "relay": "https://push.example.com",
		"seal_key": base64.StdEncoding.EncodeToString(seal), "host_ref": "host-ref",
		"events": map[string]any{"blocked": true}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_PushCommand{PushCommand: &cpb.PushCommand{RequestId: 7,
		Destination: &cpb.Destination{Host: "box"}, Command: "add", Input: input}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	done := func(id uint64) *cpb.PushCommandDone {
		return a.find("PushCommandDone", func(m *cpb.CoreToApp) bool { return m.GetPushCommandDone().GetRequestId() == id }).GetPushCommandDone()
	}
	added := done(7)
	var key struct {
		KeyID  string `json:"key_id"`
		Public string `json:"public"`
	}
	if added.GetError() != "" || json.Unmarshal(added.GetOutput(), &key) != nil || key.KeyID == "" || key.Public == "" ||
		strings.Contains(string(added.GetOutput()), "sign_key") {
		t.Fatalf("add: %q, %q", added.GetOutput(), added.GetError())
	}
	file, err := os.ReadFile(filepath.Join(box.Home, ".local", "share", "spectashell-push", "device-tag-1.json"))
	if err != nil || !strings.Contains(string(file), `"sign_key"`) {
		t.Fatalf("the registration on the host: %v", err)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_PushCommand{PushCommand: &cpb.PushCommand{RequestId: 8,
		Destination: &cpb.Destination{Host: "box"}, Command: "list"}}})
	if listed := done(8); listed.GetError() != "" || !strings.Contains(string(listed.GetOutput()), key.KeyID) ||
		strings.Contains(string(listed.GetOutput()), "sign_key") {
		t.Fatalf("list: %q, %q", listed.GetOutput(), listed.GetError())
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_PushCommand{PushCommand: &cpb.PushCommand{RequestId: 9,
		Destination: &cpb.Destination{Host: "box"}, Command: "remove", Args: []string{"device-tag-1"}}}})
	if removed := done(9); removed.GetError() != "" || !strings.Contains(string(removed.GetOutput()), key.KeyID) {
		t.Fatalf("remove: %q, %q", removed.GetOutput(), removed.GetError())
	}
	// A command the keeper program has not is refused before reaching the host.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_PushCommand{PushCommand: &cpb.PushCommand{RequestId: 10,
		Destination: &cpb.Destination{Host: "box"}, Command: "rm -rf"}}})
	if refused := done(10); refused.GetError() == "" {
		t.Fatal("an unknown command ran")
	}
}
