// pages_test.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-11-01
//
// Purpose: an agent's page command from its shell to the app and back (pages.go,
// Docs/design/05-WINDOWS.md §3), end to end: the keeper program's `page` command typed into a kept
// shell on the test host — and in a local shell of this Mac — reaches the app as a PageCommand for
// that terminal, and the app's PageReply is what the command prints; a reply's error is the
// command's failure; and a request for a keeper that is not one of the connection's terminals is
// refused.

//go:build unix

package bus

import (
	"compress/gzip"
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	cpb "github.com/kennss/sdTerm/core/gen/sdterm/core/v1"
	"github.com/kennss/sdTerm/core/internal/sshtest"
	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/host/pages"
)

// waitSocket waits until the socket at path exists; failing, it says what the core logged.
func (a *app) waitSocket(path string) {
	a.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		if _, err := os.Stat(path); err == nil {
			return
		}
		if time.Now().After(deadline) {
			a.mu.Lock()
			var logs []string
			for _, m := range a.messages {
				if l := m.GetLog(); l != nil {
					logs = append(logs, l.GetMessage())
				}
			}
			a.mu.Unlock()
			a.t.Fatalf("%s did not appear; the core logged %q", path, logs)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// pageCommand waits for the app's n-th page command (counted from 1).
func (a *app) pageCommand(n int) *cpb.PageCommand {
	a.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		a.mu.Lock()
		var commands []*cpb.PageCommand
		for _, m := range a.messages {
			if c := m.GetPageCommand(); c != nil {
				commands = append(commands, c)
			}
		}
		a.mu.Unlock()
		if len(commands) >= n {
			return commands[n-1]
		}
		if time.Now().After(deadline) {
			a.t.Fatalf("page command %d did not come; %d did", n, len(commands))
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func (a *app) type_(id uint64, text string) {
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: id,
		Kind: &pb.TerminalInput_Text{Text: text}}}})
}

func TestAnAgentInAKeptShellOnAHostUsesThePageBesideIt(t *testing.T) {
	_, runtimeDir := testKeepers(t)
	box := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	a := newApp(t)
	a.startWithSSHAndKeepers(box, box, hostKeepers(t, "test-build"), "test-build")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 100, Rows: 24},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	opened := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()

	// The connection's relay listens at this device's socket on the host.
	socket := pages.DeviceSocket(filepath.Join(runtimeDir, "pages"), "test-mac-id")
	a.waitSocket(socket)

	// The agent's command, typed in the shell, reaches the app for that terminal.
	a.type_(1, `"$HOME/.local/share/spectashell/test-build/spectashell-keeper" page snapshot -i --port 3000; echo "done-$?"`+"\n")
	cmd := a.pageCommand(1)
	var args map[string]any
	if err := json.Unmarshal([]byte(cmd.GetArgs()), &args); err != nil {
		t.Fatalf("args %q: %v", cmd.GetArgs(), err)
	}
	if cmd.GetTerminalId() != 1 || cmd.GetCommand() != "snapshot" || cmd.GetPort() != 3000 || args["interactive"] != true {
		t.Fatalf("PageCommand = %v", cmd)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_PageReply{PageReply: &cpb.PageReply{Id: cmd.GetId(),
		Text: `- button "Deploy" [ref=e7]`}}})
	a.waitScreen(1, `- button "Deploy" [ref=e7]`)
	a.waitScreen(1, "done-0")

	// The app's error is the command's failure, said on its standard error.
	a.type_(1, `"$HOME/.local/share/spectashell/test-build/spectashell-keeper" page click e99; echo "clicked-$?"`+"\n")
	cmd = a.pageCommand(2)
	if cmd.GetCommand() != "click" || cmd.GetArgs() != `{"target":{"ref":"e99"}}` {
		t.Fatalf("PageCommand = %v", cmd)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_PageReply{PageReply: &cpb.PageReply{Id: cmd.GetId(),
		Error: "No element e99 on the page now: take a new snapshot."}}})
	a.waitScreen(1, "No element e99 on the page now")
	a.waitScreen(1, "clicked-1")

	// A request for a keeper that is not one of this connection's terminals is refused, unasked.
	reply, err := pages.Ask(socket, pages.Request{Keeper: "0123456789abcdef", Command: "pages"}, 5*time.Second)
	if err != nil || reply.Error == "" {
		t.Fatalf("reply %+v, %v", reply, err)
	}
	// The keeper of this terminal is: by the id the shell's own command found.
	reply, err = pages.Ask(socket, pages.Request{Keeper: opened.GetKeeperId(), Command: "pages"}, 5*time.Second)
	_ = reply
	cmd = a.pageCommand(3)
	if cmd.GetTerminalId() != 1 || cmd.GetCommand() != "pages" {
		t.Fatalf("PageCommand = %v (%v)", cmd, err)
	}
}

// keeperProgram builds the keeper program for this machine and returns its path.
func keeperProgram(t *testing.T) string {
	t.Helper()
	dir := hostKeepers(t, "test-build")
	f, err := os.Open(filepath.Join(dir, "spectashell-keeper-"+runtime.GOOS+"-"+runtime.GOARCH+".gz"))
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	zr, err := gzip.NewReader(f)
	if err != nil {
		t.Fatal(err)
	}
	bin := filepath.Join(dir, "spectashell-keeper")
	out, err := os.OpenFile(bin, os.O_CREATE|os.O_WRONLY, 0o755)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := io.Copy(out, zr); err != nil {
		t.Fatal(err)
	}
	out.Close()
	return bin
}

func TestAnAgentInAShellOfThisMacUsesThePageBesideIt(t *testing.T) {
	_, keepers := testKeepers(t)
	program := keeperProgram(t)
	a := newApp(t)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{
		AppName: "sdTerm", AppVersion: "0.0-test", KeeperPath: os.Args[0], KeepersFolder: "sdTerm-test",
		KeepersOverride: "SDTERM_TEST_KEEPERS", Build: "test", DeviceName: "Test Mac", DeviceId: "test-mac-id"}}})
	a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	socket := pages.DeviceSocket(filepath.Join(keepers, "pages"), "test-mac-id")
	a.waitSocket(socket)

	// The shell is told the keepers' folder as the keeper program names it (the app's own name
	// for it is the test's).
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenLocal{OpenLocal: &pb.TerminalOpen{
		TerminalId: 4, Argv: []string{"/bin/sh"}, Columns: 100, Rows: 24,
		Environment: map[string]string{"SPECTASHELL_RUNTIME_DIR": keepers, "PAGE_PROGRAM": program}}}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 4 })
	a.type_(4, `"$PAGE_PROGRAM" page open http://localhost:5173/; echo "done-$?"`+"\n")
	cmd := a.pageCommand(1)
	if cmd.GetTerminalId() != 4 || cmd.GetCommand() != "open" || cmd.GetArgs() != `{"url":"http://localhost:5173/"}` {
		t.Fatalf("PageCommand = %v", cmd)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_PageReply{PageReply: &cpb.PageReply{Id: cmd.GetId(),
		Text: "Opened This Mac :5173 / beside the shell"}}})
	a.waitScreen(4, "Opened This Mac :5173 / beside the shell")
	a.waitScreen(4, "done-0")

	// Run outside any kept shell, the command says so. It is pointed at the test's keepers, never
	// the user's own, and told of no keeper.
	outside := exec.Command(program, "page", "pages")
	outside.Env = append(os.Environ(), "SPECTASHELL_RUNTIME_DIR="+keepers, pages.KeeperVariable+"=")
	out, err := outside.CombinedOutput()
	if err == nil || !strings.Contains(string(out), "this is not one") {
		t.Fatalf("outside a kept shell: %v, %q", err, out)
	}
}
