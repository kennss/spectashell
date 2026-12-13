// sshfolder_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: reading the user's SSH files and agent for the Keys and Known Hosts screens
// (sshfolder.go): the public key files with their fingerprints and comments, the agent's keys,
// known_hosts' key lines with a hashed host and a marker kept as they are and comments and broken
// lines left out; a device with no SSH folder answering empty; and nothing written.

//go:build unix

package bus

import (
	"crypto/ed25519"
	"crypto/rand"
	"net"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshc"
)

func TestTheSSHFolderIsReadNotWritten(t *testing.T) {
	// An agent holding one key, on a socket of the test's own.
	_, heldPrivate, _ := ed25519.GenerateKey(rand.Reader)
	keyring := agent.NewKeyring()
	if err := keyring.Add(agent.AddedKey{PrivateKey: heldPrivate, Comment: "agent key"}); err != nil {
		t.Fatal(err)
	}
	// A short folder: a socket's path may be at most 104 bytes on macOS, and t.TempDir's are longer.
	short, err := os.MkdirTemp("/tmp", "sda")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(short) })
	socket := filepath.Join(short, "agent.sock")
	listener, err := net.Listen("unix", socket)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go agent.ServeAgent(keyring, conn)
		}
	}()
	t.Setenv("SSH_AUTH_SOCK", socket)

	home := t.TempDir()
	dir := filepath.Join(home, ".ssh")
	os.MkdirAll(dir, 0o700)
	pub, _, _ := ed25519.GenerateKey(rand.Reader)
	key, _ := ssh.NewPublicKey(pub)
	line := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(key)))
	os.WriteFile(filepath.Join(dir, "id_ed25519.pub"), []byte(line+" me@laptop\n"), 0o644)
	os.WriteFile(filepath.Join(dir, "notes.pub"), []byte("not a key\n"), 0o644)
	known := "# a comment\n\nnas,10.0.0.5 " + line + "\n|1|c2FsdA==|aGFzaA== " + line + "\n" +
		"@cert-authority *.lab " + line + "\nbroken line\n"
	os.WriteFile(filepath.Join(dir, "known_hosts"), []byte(known), 0o600)
	before, _ := os.ReadFile(filepath.Join(dir, "known_hosts"))

	a := newApp(t)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{AppName: "sdTerm", SshDir: dir}}})
	a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ReadSshFolder{ReadSshFolder: &cpb.ReadSSHFolder{RequestId: 5}}})
	folder := a.find("SSHFolder", func(m *cpb.CoreToApp) bool { return m.GetSshFolder().GetRequestId() == 5 }).GetSshFolder()

	if folder.GetError() != "" {
		t.Fatalf("error %q", folder.GetError())
	}
	if len(folder.GetKeys()) != 1 {
		t.Fatalf("keys = %v, want the one key file", folder.GetKeys())
	}
	if k := folder.GetKeys()[0]; k.GetPath() != "~/.ssh/id_ed25519.pub" || k.GetAlgorithm() != "ssh-ed25519" ||
		k.GetFingerprint() != sshc.Fingerprint(key) || k.GetComment() != "me@laptop" {
		t.Fatalf("key = %v", k)
	}
	if len(folder.GetAgentKeys()) != 1 || folder.GetAgentKeys()[0].GetComment() != "agent key" ||
		folder.GetAgentKeys()[0].GetPath() != "" {
		t.Fatalf("agent keys = %v", folder.GetAgentKeys())
	}
	lines := folder.GetKnownHosts()
	if len(lines) != 3 {
		t.Fatalf("known_hosts = %v, want its three key lines", lines)
	}
	if lines[0].GetHosts() != "nas,10.0.0.5" || lines[0].GetFingerprint() != sshc.Fingerprint(key) || lines[0].GetMarker() != "" {
		t.Fatalf("first line = %v", lines[0])
	}
	if !strings.HasPrefix(lines[1].GetHosts(), "|1|") {
		t.Fatalf("a hashed host = %q, want it as it is", lines[1].GetHosts())
	}
	if lines[2].GetMarker() != "@cert-authority" || lines[2].GetHosts() != "*.lab" {
		t.Fatalf("a marked line = %v", lines[2])
	}
	if after, _ := os.ReadFile(filepath.Join(dir, "known_hosts")); string(after) != string(before) {
		t.Fatal("known_hosts was written")
	}
}

func TestADeviceWithNoSSHFolderReadsNothing(t *testing.T) {
	a := newApp(t)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{AppName: "sdTerm"}}})
	a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ReadSshFolder{ReadSshFolder: &cpb.ReadSSHFolder{RequestId: 1}}})
	folder := a.find("SSHFolder", func(m *cpb.CoreToApp) bool { return m.GetSshFolder() != nil }).GetSshFolder()
	if len(folder.GetKeys())+len(folder.GetAgentKeys())+len(folder.GetKnownHosts()) != 0 || folder.GetError() != "" {
		t.Fatalf("SSHFolder = %v, want it empty", folder)
	}
}
