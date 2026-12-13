// forwards_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: Port Forwarding (forwards.go): a host's port opened here carries a connection both
// ways; its number taken when free, else the next free one; a port named and in use fails; a
// connection nothing on the host takes is said while the forward runs, and the next one made
// clears it; Stop closes the port; a port that is none is refused.

//go:build unix

package bus

import (
	"bufio"
	"io"
	"net"
	"strconv"
	"strings"
	"testing"
	"time"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// echoServer answers each line with the line back, on 127.0.0.1; it stops with the test.
func echoServer(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	go func() {
		for {
			conn, err := l.Accept()
			if err != nil {
				return
			}
			go func() {
				defer conn.Close()
				io.Copy(conn, conn)
			}()
		}
	}()
	return l.Addr().(*net.TCPAddr).Port
}

func (a *app) forward(id uint64, want cpb.Forward_State) *cpb.Forward {
	a.t.Helper()
	return a.find("Forward "+want.String(), func(m *cpb.CoreToApp) bool {
		f := m.GetForward()
		return f != nil && f.GetForwardId() == id && f.GetState() == want
	}).GetForward()
}

func TestAHostsPortOpensHere(t *testing.T) {
	box := (&sshtest.Server{Password: "pw", Jumps: true}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	port := echoServer(t)

	// The port is in use here (the "host" is this machine): the next free one is opened.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_StartForward{StartForward: &cpb.StartForward{
		ForwardId: 1, Destination: &cpb.Destination{Host: "box"}, RemotePort: uint32(port)}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	running := a.forward(1, cpb.Forward_STATE_RUNNING)
	if local := int(running.GetLocalPort()); local <= port || local > port+maxTries {
		t.Fatalf("opened on %d, want the first free one after %d", local, port)
	}
	conn, err := net.DialTimeout("tcp", "127.0.0.1:"+strconv.Itoa(int(running.GetLocalPort())), 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	conn.SetDeadline(time.Now().Add(5 * time.Second))
	conn.Write([]byte("through the host\n"))
	if line, err := bufio.NewReader(conn).ReadString('\n'); err != nil || line != "through the host\n" {
		t.Fatalf("read %q, %v", line, err)
	}
	conn.Close()

	// A port named and in use here fails; nothing is asked again (the connection is shared).
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_StartForward{StartForward: &cpb.StartForward{
		ForwardId: 2, Destination: &cpb.Destination{Host: "box"}, RemotePort: 1, LocalPort: uint32(port)}}})
	if failed := a.forward(2, cpb.Forward_STATE_FAILED); !strings.Contains(failed.GetError(), strconv.Itoa(port)) {
		t.Fatalf("failed with %q, want the port named", failed.GetError())
	}

	// Nothing on the host listens on the port: the connection is closed, and the forward says why.
	// The "host" is this machine: the port here is named apart from the one there, or the forward would
	// open the very port it forwards to and connect to itself.
	// Both are taken at once, so they differ, then let go for the forward.
	first, _ := net.Listen("tcp", "127.0.0.1:0")
	second, _ := net.Listen("tcp", "127.0.0.1:0")
	nothing, here := first.Addr().(*net.TCPAddr).Port, second.Addr().(*net.TCPAddr).Port
	first.Close()
	second.Close()
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_StartForward{StartForward: &cpb.StartForward{
		ForwardId: 3, Destination: &cpb.Destination{Host: "box"}, RemotePort: uint32(nothing), LocalPort: uint32(here)}}})
	empty := a.forward(3, cpb.Forward_STATE_RUNNING)
	conn, err = net.DialTimeout("tcp", "127.0.0.1:"+strconv.Itoa(int(empty.GetLocalPort())), 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	conn.SetDeadline(time.Now().Add(5 * time.Second))
	if _, err := conn.Read(make([]byte, 1)); err == nil {
		t.Fatal("a connection nothing on the host took stayed open")
	}
	conn.Close()
	a.find("the problem said", func(m *cpb.CoreToApp) bool {
		f := m.GetForward()
		return f.GetForwardId() == 3 && strings.Contains(f.GetError(), "nothing on the host took")
	})
	if n := a.countQuestions(); n != 2 {
		t.Fatalf("%d questions, want only the first login's 2 (a forward offers no device key)", n)
	}

	// Stop closes the port here.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_StopForward{StopForward: &cpb.StopForward{ForwardId: 1}}})
	a.forward(1, cpb.Forward_STATE_STOPPED)
	if c, err := net.DialTimeout("tcp", "127.0.0.1:"+strconv.Itoa(int(running.GetLocalPort())), time.Second); err == nil {
		c.Close()
		t.Fatal("the port is still open after Stop")
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_StopForward{StopForward: &cpb.StopForward{ForwardId: 3}}})
	a.forward(3, cpb.Forward_STATE_STOPPED)
}

func TestAPortThatIsNoneIsRefused(t *testing.T) {
	for _, c := range []struct{ local, remote int }{{0, 0}, {0, 70000}, {70000, 8188}} {
		if err := checkPorts(c.local, c.remote); err == nil {
			t.Errorf("local %d, remote %d: accepted", c.local, c.remote)
		}
	}
	for _, c := range []struct{ local, remote int }{{0, 8188}, {9000, 1}, {65535, 65535}} {
		if err := checkPorts(c.local, c.remote); err != nil {
			t.Errorf("local %d, remote %d: %v", c.local, c.remote, err)
		}
	}
	// Refused before connecting: nothing is asked, and the app is told why.
	box := (&sshtest.Server{Password: "pw", Jumps: true}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_StartForward{StartForward: &cpb.StartForward{
		ForwardId: 1, Destination: &cpb.Destination{Host: "box"}, RemotePort: 0}}})
	if failed := a.forward(1, cpb.Forward_STATE_FAILED); !strings.Contains(failed.GetError(), "port 0") {
		t.Fatalf("failed with %q, want port 0 named", failed.GetError())
	}
	if n := a.countQuestions(); n != 0 {
		t.Fatalf("%d questions, want none", n)
	}
}
