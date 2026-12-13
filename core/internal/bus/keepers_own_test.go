// keepers_own_test.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-12-13
//
// Purpose: this Mac's own keepers (keepers.go): a keeper a connection to this Mac started — run by
// the keeper program the installer puts in ~/.local/share/spectashell — shares the keepers' folder with
// the app's local shells, and is neither given back at start (Ready.kept, which the app restores as
// local tabs) nor listed as this Mac's own (ListKept here). MacbookPro's two shells, opened over
// SSH, came back as local tabs and were taken from the device that held them (2026-10-25).

//go:build unix

package bus

import (
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/host/hostkeeper"
	"github.com/kennss/spectashell-keeper/keeper"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
)

func TestAKeeperAConnectionToThisMacStartedIsNotItsOwn(t *testing.T) {
	_, keepers := testKeepers(t)
	// The keeper program where the installer puts it, in a home of the test's: built first, as the
	// build itself reads the home (its module cache).
	b, err := os.ReadFile(keeperProgram(t))
	if err != nil {
		t.Fatal(err)
	}
	home := t.TempDir()
	t.Setenv("HOME", home)
	installed := filepath.Join(home, ".local", "share", "spectashell", "test-build", "spectashell-keeper")
	os.MkdirAll(filepath.Dir(installed), 0o700)
	if err := os.WriteFile(installed, b, 0o755); err != nil {
		t.Fatal(err)
	}

	// A shell of this Mac's own.
	first := newApp(t)
	first.start(keepers, "")
	first.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 1, Argv: []string{"/bin/sh"}, Persist: true, Columns: 60, Rows: 24}}})
	own := first.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).
		GetOpened().GetKeeperId()
	first.core.Stop()

	// One a connection to this Mac started, as the core does on a host.
	request, _ := json.Marshal(hostkeeper.StartRequest{Argv: []string{"/bin/sh"},
		Meta: keeper.Meta{Owner: "sdTerm", Persist: true}})
	start := exec.Command(installed, "start")
	start.Env = append(os.Environ(), "SPECTASHELL_RUNTIME_DIR="+keepers)
	start.Stdin = strings.NewReader(string(request))
	out, err := start.Output()
	var answer hostkeeper.StartAnswer
	if err != nil || json.Unmarshal(out, &answer) != nil || answer.KeeperID == "" {
		t.Fatalf("start: %v, %s", err, out)
	}
	if len(keeper.List(keepers)) != 2 {
		t.Fatalf("the folder holds %d keepers", len(keeper.List(keepers)))
	}

	// Started again, the app is given back its own shell only, and lists only it as this Mac's.
	second := newApp(t)
	ready := second.start(keepers, "")
	if len(ready.GetKept()) != 1 || ready.GetKept()[0].GetKeeperId() != own {
		t.Fatalf("kept %v, want only %s", ready.GetKept(), own)
	}
	second.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: 3, Here: true}}})
	listed := second.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == 3 })
	if kept := listed.GetKeptOnHost().GetKept(); len(kept) != 1 || kept[0].GetKeeperId() != own {
		t.Fatalf("listed %v, want only %s", kept, own)
	}
}
