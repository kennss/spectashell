// keepers_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: terminals in keepers on hosts (hosts.go, Docs/DESIGN.md §5.3), driven as the app drives
// them against the test SSH server, whose commands run on this machine: the keeper is put on the
// host and a shell started in it; the network drops and the terminal connects again by itself,
// its screen back from the keeper; Close hangs the keeper up; and a keeper to adopt that is gone
// is reported, with the host's restart.

//go:build unix

package bus

import (
	"compress/gzip"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	cpb "github.com/kennss/sdTerm/core/gen/sdterm/core/v1"
	"github.com/kennss/sdTerm/core/internal/sshtest"
	pb "github.com/kennss/sdTerm/engine/gen/terminal/v1"
	"github.com/kennss/sdTerm/engine/keeper"
)

// hostKeepers builds the keeper for this machine as build, gzipped as the app carries it.
func hostKeepers(t *testing.T, build string) string {
	t.Helper()
	dir := t.TempDir()
	bin := filepath.Join(dir, "bin")
	cmd := exec.Command("go", "build", "-ldflags", "-X main.build="+build, "-o", bin, "../../cmd/sdterm-keeper")
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}
	raw, _ := os.ReadFile(bin)
	f, err := os.Create(filepath.Join(dir, "sdterm-keeper-"+runtime.GOOS+"-"+runtime.GOARCH+".gz"))
	if err != nil {
		t.Fatal(err)
	}
	zw := gzip.NewWriter(f)
	zw.Write(raw)
	zw.Close()
	f.Close()
	os.Remove(bin)
	return dir
}

func TestAShellInAKeeperOnAHost(t *testing.T) {
	_, runtimeDir := testKeepers(t) // the host's keepers' folder; hung up when the test ends
	box := (&sshtest.Server{Password: "pw", Env: []string{"SDTERM_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")

	open := &cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20, RestorationId: "pane-1"},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}}
	a.send(open)
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	opened := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	if !keeper.ValidID(opened.GetKeeperId()) || opened.GetHostBoot() == "" {
		t.Fatalf("Opened = %v", opened)
	}
	if list := keeper.List(runtimeDir); len(list) != 1 || list[0].KeeperID != opened.GetKeeperId() ||
		list[0].Build != "test-build" || list[0].Meta.RestorationID != "pane-1" {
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
	a.answer(a.question(4, "the password again").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.find("Opened again", func(m *cpb.CoreToApp) bool {
		o := m.GetOpened()
		return o.GetTerminalId() == 1 && o.GetKeeperId() == opened.GetKeeperId() && o != opened
	})
	a.waitScreen(1, "kept-21 sdTerm")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo after-$((3*3))\n"}}}})
	a.waitScreen(1, "after-9")

	// Close hangs the keeper up.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })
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
	a.find("open_failed", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 2 && m.GetEvent().GetOpenFailed() != ""
	})
}
