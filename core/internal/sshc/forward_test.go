// forward_test.go
// Author: Kennt Kim
// Created: 2026-10-29 · Last updated: 2026-12-13
//
// Purpose: the agent forwarded to a host (forward.go), reached from the host as a program there
// reaches it: the Mac agent's keys sign as they do in OpenSSH; this device's key is offered beside
// them and signs only once its owner says so, each time, told which host asks and what for; a
// request turned down takes the device key off the connection; the host cannot change the agent;
// and with no agent on the device (an iPad) the device key is forwarded alone.

//go:build unix

package sshc

import (
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/rand"
	"net"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"

	"github.com/kennss/spectashell/core/internal/sshtest"
)

// macAgent serves a keyring holding one Ed25519 key on a socket, as the Mac's SSH agent does.
func macAgent(t *testing.T) (socket string, key ssh.PublicKey) {
	t.Helper()
	dir, err := os.MkdirTemp("/tmp", "ag")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	ring := agent.NewKeyring()
	if err := ring.Add(agent.AddedKey{PrivateKey: priv, Comment: "mac"}); err != nil {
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

// forwardedTo connects to a test server with the agent forwarded and returns the agent as the host
// reaches it, and the host's name as questions say it.
func forwardedTo(t *testing.T, macSocket string, p *prompter, device ssh.PublicKey) (agent.ExtendedAgent, string) {
	t.Helper()
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	hop := hopTo(s, "u")
	hop.Agent = macSocket
	d := &Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(t.TempDir(), "kh")}, Keys: Keys{Device: device}}
	c, err := d.Dial(ctx(t), []Hop{hop}, p)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(c.Close)
	sh, err := OpenShell(c, func() {}, ShellOptions{Columns: 80, Rows: 24, ForwardAgent: true})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(sh.Close)
	ag, closer, err := s.Agent()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { closer.Close() })
	return ag, hop.Label()
}

// loginRequest is what a program on the host has the agent sign to log in elsewhere as user.
func loginRequest(user string, key ssh.PublicKey) []byte {
	return ssh.Marshal(struct {
		Session []byte
		Kind    byte
		User    string
		Service string
		Method  string
		Signed  bool
		Algo    string
		Key     []byte
	}{[]byte("session-id"), 50, user, "ssh-connection", "publickey", true, key.Type(), key.Marshal()})
}

func TestTheDeviceKeyIsForwardedAndSignsOnlyWhenItsOwnerSaysSo(t *testing.T) {
	socket, macKey := macAgent(t)
	device, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&device.PublicKey)
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}, device: device}
	ag, host := forwardedTo(t, socket, p, devicePub)

	keys, err := ag.List()
	if err != nil || len(keys) != 2 {
		t.Fatalf("List = %v, %v", keys, err)
	}
	if string(keys[0].Blob) != string(macKey.Marshal()) || string(keys[1].Blob) != string(devicePub.Marshal()) ||
		keys[1].Comment != DeviceKeyComment {
		t.Fatalf("the Mac agent's key, then this device's: %v", keys)
	}

	// The Mac agent's key signs as OpenSSH forwards it, asking no one here.
	p.mu.Lock()
	p.asked = nil
	p.mu.Unlock()
	data := loginRequest("kennt", macKey)
	sig, err := ag.Sign(macKey, data)
	if err != nil || macKey.Verify(data, sig) != nil {
		t.Fatalf("the Mac agent's key: %v", err)
	}
	if len(p.questions()) != 0 {
		t.Fatalf("asked %v for the Mac agent's key", p.questions())
	}

	// The device key asks its owner each time, saying the host and what for.
	data = loginRequest("kennt", devicePub)
	for range 2 {
		sig, err = ag.Sign(devicePub, data)
		if err != nil || devicePub.Verify(data, sig) != nil {
			t.Fatalf("the device key: %v", err)
		}
	}
	asked := "forwarded:" + host + ":log in as kennt on another host"
	want := []string{asked, asked}
	if got := p.questions(); !slices.Equal(got, want) {
		t.Fatalf("asked %q", got)
	}

	// The host cannot change the agent.
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	if err := ag.Add(agent.AddedKey{PrivateKey: priv}); err == nil {
		t.Fatal("the host added a key")
	}
	if err := ag.RemoveAll(); err == nil {
		t.Fatal("the host removed the keys")
	}
	if err := ag.Lock([]byte("x")); err == nil {
		t.Fatal("the host locked the agent")
	}
	if keys, _ := ag.List(); len(keys) != 2 {
		t.Fatalf("the agent changed: %v", keys)
	}

	// Turned down once, the device key leaves the connection: it is no longer listed, and a request
	// for it is refused without asking again.
	p.mu.Lock()
	p.device, p.asked = nil, nil
	p.mu.Unlock()
	if _, err := ag.Sign(devicePub, data); err == nil {
		t.Fatal("signed though turned down")
	}
	if _, err := ag.Sign(devicePub, data); err == nil {
		t.Fatal("signed after being turned down")
	}
	if got := p.questions(); len(got) != 1 {
		t.Fatalf("asked %q after being turned down", got)
	}
	if keys, _ := ag.List(); len(keys) != 1 || string(keys[0].Blob) != string(macKey.Marshal()) {
		t.Fatalf("still listed after being turned down: %v", keys)
	}
}

// An iPad or iPhone has no SSH agent: it forwards this device's key alone.
func TestWithNoAgentTheDeviceKeyIsForwardedAlone(t *testing.T) {
	device, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&device.PublicKey)
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}, device: device}
	ag, _ := forwardedTo(t, "", p, devicePub)
	keys, err := ag.List()
	if err != nil || len(keys) != 1 || string(keys[0].Blob) != string(devicePub.Marshal()) {
		t.Fatalf("List = %v, %v", keys, err)
	}
	data := loginRequest("root", devicePub)
	if sig, err := ag.Sign(devicePub, data); err != nil || devicePub.Verify(data, sig) != nil {
		t.Fatalf("Sign: %v", err)
	}
}

func TestWhatASignatureIsForIsReadFromItsData(t *testing.T) {
	_, priv, _ := ed25519.GenerateKey(rand.Reader)
	signer, _ := ssh.NewSignerFromKey(priv)
	key := signer.PublicKey()
	sshsig := func(namespace string) []byte {
		return append([]byte("SSHSIG"), ssh.Marshal(struct{ Namespace, Reserved, Hash, Digest string }{
			namespace, "", "sha512", strings.Repeat("x", 64)})...)
	}
	bound := ssh.Marshal(struct {
		Session               []byte
		Kind                  byte
		User, Service, Method string
		Signed                bool
		Algo                  string
		Key, HostKey          []byte
	}{[]byte("id"), 50, "deploy", "ssh-connection", "publickey-hostbound-v00@openssh.com", true, key.Type(),
		key.Marshal(), key.Marshal()})
	for _, c := range []struct {
		data []byte
		want string
	}{
		{loginRequest("kennt", key), "log in as kennt on another host"},
		{bound, "log in as deploy on another host"},
		{sshsig("git"), "sign a git commit or tag"},
		{sshsig("file"), "sign a file"},
		{sshsig("ci@example.com"), "sign data for ci@example.com"},
		{[]byte("anything at all"), "sign data"},
	} {
		if got := signPurpose(c.data); got != c.want {
			t.Errorf("signPurpose = %q, want %q", got, c.want)
		}
	}
}
