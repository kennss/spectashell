// telnet_test.go
// Author: Kennt Kim
// Created: 2026-10-29 · Last updated: 2026-12-13
//
// Purpose: a telnet session the app connects itself (telnet.go, Docs/design/02-CONNECTIONS.md §6):
// its connecting told, its output drawn, its typing sent with Return as the network's end of line,
// the server's closing ending it; a server that cannot be reached said so; and Ready naming this
// Mac as hosts name it.

//go:build unix

package bus

import (
	"bufio"
	"io"
	"net"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
)

func openTelnet(id uint64, host string, port int) *cpb.AppToCore {
	return &cpb.AppToCore{Kind: &cpb.AppToCore_OpenTelnet{OpenTelnet: &cpb.OpenTelnet{
		Terminal: &pb.TerminalOpen{TerminalId: id, Columns: 80, Rows: 24}, Host: host, Port: uint32(port)}}}
}

func TestATelnetSessionTheAppConnects(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	heard := make(chan string, 1)
	go func() {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		io.ReadFull(conn, make([]byte, 9)) // the terminal's opening requests
		conn.Write([]byte("Switch> "))
		line, _ := bufio.NewReader(conn).ReadString('\n')
		heard <- line
		conn.Write([]byte("\r\nGoodbye\r\n"))
	}()
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, filepath.Join(t.TempDir(), "crash.log"))
	_, port, _ := net.SplitHostPort(listener.Addr().String())
	n, _ := strconv.Atoi(port)
	a.send(openTelnet(1, "127.0.0.1", n))
	a.waitScreen(1, "Switch>")
	a.find("told it is not encrypted", func(m *cpb.CoreToApp) bool {
		return m.GetConnectProgress().GetTerminalId() == 1 && strings.Contains(m.GetConnectProgress().GetLine(), "not encrypted")
	})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "enable\r"}}}})
	if got := <-heard; got != "enable\r\n" {
		t.Fatalf("the server heard %q", got)
	}
	a.waitScreen(1, "Goodbye")
	a.find("the session's end", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 1 && m.GetEvent().GetExited() != nil
	})
}

func TestATelnetServerThatCannotBeReachedIsSaidSo(t *testing.T) {
	listener, _ := net.Listen("tcp", "127.0.0.1:0")
	_, port, _ := net.SplitHostPort(listener.Addr().String())
	listener.Close() // nothing listens there now
	n, _ := strconv.Atoi(port)
	_, keepers := testKeepers(t)
	a := newApp(t)
	a.start(keepers, filepath.Join(t.TempDir(), "crash.log"))
	a.send(openTelnet(1, "127.0.0.1", n))
	failed := a.find("OpenFailed", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 1 && m.GetEvent().GetOpenFailed() != ""
	})
	if !strings.Contains(failed.GetEvent().GetOpenFailed(), "refused") {
		t.Fatalf("open failed: %q", failed.GetEvent().GetOpenFailed())
	}
}

// Ready names this Mac as a host's probe names it, so a serial port on it is found through the
// book's host that is this Mac.
func TestReadyNamesThisMacAsHostsAreNamed(t *testing.T) {
	out, err := exec.Command("sh", "-c", `ioreg -rd1 -c IOPlatformExpertDevice | sed -n 's/.*"IOPlatformUUID" = "\(.*\)"/\1/p'`).Output()
	if err != nil || strings.TrimSpace(string(out)) == "" {
		t.Skip("no IOPlatformUUID here")
	}
	_, keepers := testKeepers(t)
	a := newApp(t)
	if ready := a.start(keepers, filepath.Join(t.TempDir(), "crash.log")); ready.GetMachine() != machineDigest(string(out)) {
		t.Fatalf("Ready.machine = %q, want %q", ready.GetMachine(), machineDigest(string(out)))
	}
}
