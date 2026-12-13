// agent_test.go
// Author: Kennt Kim
// Created: 2026-10-29 · Last updated: 2026-12-13
//
// Purpose: the agent forwarded to a shell kept on a host (Attach with forward, keeper/agent.go),
// over SSH to the test server, which forwards an agent as sshd does: a shell started with it names
// its keeper's agent link, the attach that forwards the agent points the link at it — the agent
// the device forwards, reached from the host — and takes it back as it leaves; an attach that does
// not forward leaves no agent there.
//
// Notes:
// - Moved here from core/internal/hostkeeper on 2026-10-29, when hostkeeper was split
//   (keeperssh.go).

//go:build unix

package keeperssh

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"errors"
	"io/fs"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"

	"github.com/kennss/spectashell-keeper/host/hostkeeper"
	"github.com/kennss/spectashell-keeper/keeper"
	"github.com/kennss/spectashell/core/internal/sshc"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// deviceAgent serves a keyring holding one key on a socket, as the Mac's SSH agent does.
func deviceAgent(t *testing.T) (socket string, key ssh.PublicKey) {
	t.Helper()
	dir, err := os.MkdirTemp("/tmp", "ag")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	ring := agent.NewKeyring()
	if err := ring.Add(agent.AddedKey{PrivateKey: priv}); err != nil {
		t.Fatal(err)
	}
	socket = filepath.Join(dir, "agent.sock")
	ln, err := net.Listen("unix", socket)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() { _ = agent.ServeAgent(ring, c); c.Close() }()
		}
	}()
	signer, _ := ssh.NewSignerFromKey(priv)
	return socket, signer.PublicKey()
}

// eventually waits for ok, which the keeper program on the host makes true by itself.
func eventually(t *testing.T, what string, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for !ok() {
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s", what)
		}
		time.Sleep(20 * time.Millisecond)
	}
}

func TestAKeptShellUsesTheAgentOfTheDeviceHoldingIt(t *testing.T) {
	runtimeDir, err := os.MkdirTemp("/tmp", "hk")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(runtimeDir) })
	os.Chmod(runtimeDir, 0o700)
	s := (&sshtest.Server{Password: "pw", Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	socket, key := deviceAgent(t)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	client, err := (&sshc.Dialer{KnownHosts: &sshc.KnownHosts{}}).Dial(ctx, []sshc.Hop{{Name: "test",
		Host: "127.0.0.1", Port: s.Port(), User: "u", KnownHostsAddress: s.Addr, KnownHostsName: s.Addr,
		Agent: socket}}, trustAll{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(client.Close)
	folder := filepath.Join(hostkeeper.Programs(s.Home), "ha")
	if out, err := exec.Command("go", "build", "-ldflags", "-X main.build=ha", "-o",
		filepath.Join(folder, "spectashell-keeper"), "github.com/kennss/spectashell-keeper/cmd/spectashell-keeper").CombinedOutput(); err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}
	p := Program{Build: "ha"}

	// The shell names the keeper's agent link, a path of its own that never changes.
	said := filepath.Join(s.Home, "agent-said")
	id, err := Start(client, p, hostkeeper.StartRequest{Argv: []string{"/bin/sh", "-c",
		`echo "$SSH_AUTH_SOCK" > "$HOME/agent-said"; exec sleep 60`}, Agent: true, Columns: 80, Rows: 24,
		Meta: keeper.Meta{Owner: "test", Persist: true}})
	if err != nil {
		t.Fatal(err)
	}
	link := keeper.AgentPath(keeper.SocketPath(runtimeDir, id))
	eventually(t, "the shell to say its agent", func() bool {
		b, err := os.ReadFile(said)
		return err == nil && strings.TrimSpace(string(b)) == link
	})

	// Attached with the agent forwarded, the link reaches the device's agent.
	conn, err := Attach(client, p, id, func() {}, client.ForwardAgentTo)
	if err != nil {
		t.Fatal(err)
	}
	eventually(t, "the link to reach the device's agent", func() bool {
		c, err := net.Dial("unix", link)
		if err != nil {
			return false
		}
		defer c.Close()
		keys, err := agent.NewClient(c).List()
		return err == nil && len(keys) == 1 && string(keys[0].Blob) == string(key.Marshal())
	})

	// Leaving, the attach takes the link back; attached again without forwarding, there is none.
	conn.Close()
	eventually(t, "the link to be taken back", func() bool {
		_, err := os.Lstat(link)
		return errors.Is(err, fs.ErrNotExist)
	})
	plain, err := Attach(client, p, id, func() {}, nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Lstat(link); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("an attach without the agent made the link (%v)", err)
	}
	plain.Hangup(keeper.Who{})
	eventually(t, "the keeper to end", func() bool { return len(keeper.List(runtimeDir)) == 0 })
}
