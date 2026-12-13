// sshc_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: the SSH client against the test server (sshtest): a host key asked about once,
// then trusted, and a changed one refused until forgotten; a key file's passphrase asked only for
// the key the host takes, an RSA key signing with rsa-sha2; a one-time code after a key; a password
// login, the device key put on the host, and the next login by the device key alone; a jump; a
// shell's size, environment, echo and exit; two terminals sharing one connection and one login;
// and a dropped connection losing its shell, not ending it. Also Route, from a book; and sdTerm's
// known_hosts as it syncs: listed, added to, one key forgotten, and a key the user trusted told.

//go:build unix

package sshc

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/pem"
	"errors"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/knownhosts"

	"github.com/kennss/spectashell-keeper/keeper"
	"github.com/kennss/spectashell/core/internal/sshconfig"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// prompter answers as the test says and records what it was asked.
type prompter struct {
	mu      sync.Mutex
	asked   []string // "hostkey", "password", "passphrase:<file>", "prompt:<text>", "sign"
	trust   bool
	secrets map[string]string // by kind: "password", "passphrase", "prompt"
	device  *ecdsa.PrivateKey
	// away: the app is not in front, so the device key's owner cannot be asked (ErrNotInFront).
	away bool
	// knownAs: what each key question said the key is trusted for already.
	knownAs [][]string
}

func (p *prompter) note(s string) {
	p.mu.Lock()
	p.asked = append(p.asked, s)
	p.mu.Unlock()
}

func (p *prompter) questions() []string {
	p.mu.Lock()
	defer p.mu.Unlock()
	return append([]string(nil), p.asked...)
}

func (p *prompter) TrustHostKey(_ context.Context, q KeyQuestion) (bool, error) {
	p.note("hostkey")
	p.mu.Lock()
	p.knownAs = append(p.knownAs, q.KnownAs)
	p.mu.Unlock()
	return p.trust, nil
}

func (p *prompter) Secret(_ context.Context, _ string, q Secret) (string, error) {
	kind := map[SecretKind]string{SecretPassword: "password", SecretPassphrase: "passphrase", SecretPrompt: "prompt"}[q.Kind]
	switch q.Kind {
	case SecretPassphrase:
		p.note("passphrase:" + filepath.Base(q.Prompt))
	case SecretPrompt:
		p.note("prompt:" + q.Prompt)
	default:
		p.note(kind)
	}
	if s, ok := p.secrets[kind]; ok {
		return s, nil
	}
	return "", ErrCancelled
}

// SignWithDeviceKey signs as the app does with CryptoKit: SHA-256, P-256, raw r and s.
func (p *prompter) SignWithDeviceKey(_ context.Context, _ string, data []byte) ([]byte, error) {
	p.note("sign")
	return p.signDevice(data)
}

// SignForwarded signs as SignWithDeviceKey does, noting the host that asked and what for.
func (p *prompter) SignForwarded(_ context.Context, host string, data []byte, purpose string) ([]byte, error) {
	p.note("forwarded:" + host + ":" + purpose)
	return p.signDevice(data)
}

// signDevice is the device key's signature, or ErrCancelled when the owner turns it down.
func (p *prompter) signDevice(data []byte) ([]byte, error) {
	if p.away {
		return nil, ErrNotInFront
	}
	if p.device == nil {
		return nil, ErrCancelled // the owner turned Face ID down
	}
	sum := sha256.Sum256(data)
	r, s, err := ecdsa.Sign(rand.Reader, p.device, sum[:])
	if err != nil {
		return nil, err
	}
	raw := make([]byte, 64)
	r.FillBytes(raw[:32])
	s.FillBytes(raw[32:])
	return raw, nil
}

func hopTo(s *sshtest.Server, user string) Hop {
	return Hop{Name: "test", Host: "127.0.0.1", Port: s.Port(), User: user, KnownHostsAddress: s.Addr,
		KnownHostsName: "[127.0.0.1]:" + strings.TrimPrefix(s.Addr, "127.0.0.1:")}
}

func ctx(t *testing.T) context.Context {
	c, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	t.Cleanup(cancel)
	return c
}

// A key never seen for an address but trusted for another — the machine by another address — is
// asked about with the names it is trusted for, from sdTerm's file and the user's; a hashed name is
// left out, and a key trusted nowhere is asked about with none (2026-10-27, the review's "already
// known key").
func TestAKeyTrustedForAnotherNameIsAskedAboutWithIt(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	dir := t.TempDir()
	line := func(names string) string {
		return names + " " + strings.TrimSpace(string(ssh.MarshalAuthorizedKey(s.HostKeys[0].PublicKey())))
	}
	other := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(sshtest.NewHostKey(t).PublicKey())))
	own := filepath.Join(dir, "known_hosts")
	user := filepath.Join(dir, "user_known_hosts")
	if err := os.WriteFile(own, []byte(line("100.64.0.10")+"\nnas "+other+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	hashed := "|1|aGFzaA==|bmFtZQ=="
	if err := os.WriteFile(user, []byte(line("203.0.113.10,"+hashed)+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	d := &Dialer{KnownHosts: &KnownHosts{Own: own}}
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	hop := hopTo(s, "u")
	hop.KnownHostsFiles = []string{user}
	c, err := d.Dial(ctx(t), []Hop{hop}, p)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if len(p.knownAs) != 1 || strings.Join(p.knownAs[0], ",") != "100.64.0.10,203.0.113.10" {
		t.Fatalf("asked with %q", p.knownAs)
	}
	// A key trusted nowhere: none.
	s.SetHostKeys(sshtest.NewHostKey(t))
	fresh := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	d2 := &Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(dir, "fresh_known_hosts")}}
	if c, err = d2.Dial(ctx(t), []Hop{hopTo(s, "u")}, fresh); err != nil {
		t.Fatal(err)
	}
	c.Close()
	if len(fresh.knownAs) != 1 || len(fresh.knownAs[0]) != 0 {
		t.Fatalf("asked with %q, want none", fresh.knownAs)
	}
}

func TestAHostKeyIsAskedOnceAndAChangedOneRefused(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	kh := &KnownHosts{Own: filepath.Join(t.TempDir(), "known_hosts")}
	d := &Dialer{KnownHosts: kh}
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	c, err := d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	c, err = d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if got := strings.Join(p.questions(), ","); got != "hostkey,password,password" {
		t.Fatalf("asked %s, want the host key once", got)
	}
	// The host is reinstalled: a new key is refused, and asked about once forgotten.
	s.SetHostKeys(sshtest.NewHostKey(t))
	_, err = d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	var changed *HostKeyChangedError
	if !errors.As(err, &changed) || changed.Host != hopTo(s, "u").KnownHostsName || changed.TrustedFile != kh.Own {
		t.Fatalf("err = %v, want the changed key refused", err)
	}
	if err := kh.Forget(changed.Host, nil); err != nil {
		t.Fatal(err)
	}
	p.mu.Lock()
	p.asked = nil
	p.mu.Unlock()
	if c, err = d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p); err != nil {
		t.Fatal(err)
	}
	c.Close()
	if got := strings.Join(p.questions(), ","); got != "hostkey,password" {
		t.Fatalf("after forgetting, asked %s", got)
	}
}

// What syncs between devices (Docs/design/06-SYNC.md §1): sdTerm's file is listed; keys from
// another device are added once, without asking, and a key added there is trusted here; one key is
// forgotten and the host's other stays. OnChange tells only of a key the user trusted on a
// connection: the caller of Trust and Forget knows of their changes.
func TestTrustedKeysAreListedAddedAndForgottenOneByOne(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	changes := 0
	kh := &KnownHosts{Own: filepath.Join(t.TempDir(), "known_hosts"), OnChange: func() { changes++ }}
	if got, err := kh.Trusted(); err != nil || len(got) != 0 {
		t.Fatalf("no file: %v %v", got, err)
	}
	hop := hopTo(s, "u")
	hostKey := s.HostKeys[0].PublicKey()
	other := sshtest.NewHostKey(t).PublicKey()
	synced := []TrustedKey{{Host: hop.KnownHostsName, Key: hostKey}, {Host: "[nas]:2222", Key: other}}
	if err := kh.Trust(synced); err != nil {
		t.Fatal(err)
	}
	if err := kh.Trust(synced); err != nil { // the same keys again: nothing changes
		t.Fatal(err)
	}
	got, err := kh.Trusted()
	if err != nil || len(got) != 2 || got[0].Host != hop.KnownHostsName || got[1].Host != "[nas]:2222" ||
		string(got[1].Key.Marshal()) != string(other.Marshal()) {
		t.Fatalf("trusted = %v, %v", got, err)
	}
	// A key trusted on another device is trusted here: nothing is asked.
	p := &prompter{secrets: map[string]string{"password": "pw"}}
	c, err := (&Dialer{KnownHosts: kh}).Dial(ctx(t), []Hop{hop}, p)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if q := strings.Join(p.questions(), ","); q != "password" {
		t.Fatalf("asked %s", q)
	}
	// One of a host's two keys forgotten: the other stays.
	if err := kh.Trust([]TrustedKey{{Host: "[nas]:2222", Key: hostKey}}); err != nil {
		t.Fatal(err)
	}
	if err := kh.Forget("[nas]:2222", other); err != nil {
		t.Fatal(err)
	}
	if err := kh.Forget("[nas]:2222", other); err != nil { // gone already: nothing changes
		t.Fatal(err)
	}
	got, _ = kh.Trusted()
	if len(got) != 2 || got[1].Host != "[nas]:2222" || string(got[1].Key.Marshal()) != string(hostKey.Marshal()) {
		t.Fatalf("after forgetting one key: %v", got)
	}
	if changes != 0 {
		t.Fatalf("told %d changes of Trust and Forget", changes)
	}
	// The user trusts another host's key on a connection: that is told.
	other2 := (&sshtest.Server{Password: "pw"}).Start(t)
	p = &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	if c, err = (&Dialer{KnownHosts: kh}).Dial(ctx(t), []Hop{hopTo(other2, "u")}, p); err != nil {
		t.Fatal(err)
	}
	c.Close()
	if got, _ = kh.Trusted(); changes != 1 || len(got) != 3 {
		t.Fatalf("after trusting a key on a connection: %d changes, %d keys", changes, len(got))
	}
}

// A host on port 22 is named without its port in known_hosts, as OpenSSH writes it, and found there
// (2026-10-23: every real host on 22 failed with "missing port in address" before this).
func TestAHostOnPort22IsFoundUnderItsName(t *testing.T) {
	key := sshtest.NewHostKey(t).PublicKey()
	other := sshtest.NewHostKey(t).PublicKey()
	dir := t.TempDir()
	user := filepath.Join(dir, "known_hosts")
	os.WriteFile(user, []byte(knownhosts.Line([]string{"box.example"}, key)+"\n"), 0o600)
	hops, err := Route(Destination{Host: "box.example"}, Env{SSHDir: dir, Home: dir, LocalUser: "me"})
	if err != nil {
		t.Fatal(err)
	}
	hop := hops[0]
	if hop.KnownHostsName != "box.example" || hop.KnownHostsAddress != "box.example:22" {
		t.Fatalf("names: %q %q", hop.KnownHostsName, hop.KnownHostsAddress)
	}
	kh := &KnownHosts{Own: filepath.Join(dir, "own")}
	p := &prompter{}
	check := kh.callback(ctx(t), hop, p)
	if err := check(hop.Address(), &net.TCPAddr{IP: net.IPv4(10, 0, 0, 2), Port: 22}, key); err != nil {
		t.Fatalf("the trusted key: %v", err)
	}
	var changed *HostKeyChangedError
	if err := check(hop.Address(), &net.TCPAddr{IP: net.IPv4(10, 0, 0, 2), Port: 22}, other); !errors.As(err, &changed) {
		t.Fatalf("another key: %v", err)
	}
	if got := kh.algorithms(hop); len(got) != 1 || got[0] != ssh.KeyAlgoED25519 {
		t.Fatalf("algorithms = %v", got)
	}
	if len(p.questions()) != 0 {
		t.Fatalf("asked %v", p.questions())
	}
}

func TestAHostWithSeveralKeysIsAskedForTheTrustedOnesAlgorithm(t *testing.T) {
	rsaKey, _ := rsa.GenerateKey(rand.Reader, 2048)
	rsaHost, _ := ssh.NewSignerFromKey(rsaKey)
	s := (&sshtest.Server{Password: "pw", HostKeys: []ssh.Signer{rsaHost}}).Start(t)
	kh := &KnownHosts{Own: filepath.Join(t.TempDir(), "known_hosts")}
	d := &Dialer{KnownHosts: kh}
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	c, err := d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p) // trusts the RSA key
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	// The host now offers an Ed25519 key first, which x/crypto would prefer: the RSA one is asked for.
	s.SetHostKeys(sshtest.NewHostKey(t), rsaHost)
	if c, err = d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p); err != nil {
		t.Fatalf("a host with another key besides the trusted one: %v", err)
	}
	c.Close()
}

// writeKey writes key to dir/name in OpenSSH's format, encrypted when passphrase is not empty.
func writeKey(t *testing.T, dir, name string, key any, passphrase string) ssh.PublicKey {
	t.Helper()
	var block *pem.Block
	var err error
	if passphrase != "" {
		block, err = ssh.MarshalPrivateKeyWithPassphrase(key, "", []byte(passphrase))
	} else {
		block, err = ssh.MarshalPrivateKey(key, "")
	}
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, name), pem.EncodeToMemory(block), 0o600); err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(key)
	if err != nil {
		t.Fatal(err)
	}
	return signer.PublicKey()
}

func TestAPassphraseIsAskedOnlyForTheKeyTheHostTakes(t *testing.T) {
	dir := t.TempDir()
	other, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	writeKey(t, dir, "id_other", other, "secret-other") // not on the host: never unlocked
	rsaKey, _ := rsa.GenerateKey(rand.Reader, 2048)
	taken := writeKey(t, dir, "id_rsa", rsaKey, "secret-rsa")
	s := (&sshtest.Server{Keys: []ssh.PublicKey{taken}}).Start(t)
	hop := hopTo(s, "u")
	hop.IdentityFiles = []string{filepath.Join(dir, "id_other"), filepath.Join(dir, "id_rsa")}
	p := &prompter{trust: true, secrets: map[string]string{"passphrase": "secret-rsa"}}
	c, err := (&Dialer{KnownHosts: &KnownHosts{}}).Dial(ctx(t), []Hop{hop}, p)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	if got := strings.Join(p.questions(), ","); got != "hostkey,passphrase:id_rsa" {
		t.Fatalf("asked %s", got)
	}
	if c.Login.TypedOnly() {
		t.Fatal("a key login counted as typed only")
	}
}

func TestACodeAfterAKey(t *testing.T) {
	dir := t.TempDir()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	pub := writeKey(t, dir, "id_ecdsa", key, "")
	s := (&sshtest.Server{Keys: []ssh.PublicKey{pub}, Code: "123456", KeyThenCode: true}).Start(t)
	hop := hopTo(s, "u")
	hop.IdentityFiles = []string{filepath.Join(dir, "id_ecdsa")}
	p := &prompter{trust: true, secrets: map[string]string{"prompt": "123456"}}
	c, err := (&Dialer{KnownHosts: &KnownHosts{}}).Dial(ctx(t), []Hop{hop}, p)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if got := strings.Join(p.questions(), ","); got != "hostkey,prompt:Verification code: " {
		t.Fatalf("asked %s", got)
	}
}

// A host that takes the device key and a password: the owner turning the device key's signature
// down stops the login, rather than x/crypto going on to the password — whose login the app then
// offered to put the device key on, though the host had it (the M5 iPad, 2026-10-24).
func TestADeviceKeyTurnedDownStopsTheLogin(t *testing.T) {
	device, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&device.PublicKey)
	s := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}, Password: "pw"}).Start(t)
	d := &Dialer{KnownHosts: &KnownHosts{}, Keys: Keys{Device: devicePub}}
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	_, err := d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if !errors.Is(err, ErrCancelled) {
		t.Fatalf("Dial = %v", err)
	}
	if got := strings.Join(p.questions(), ","); got != "hostkey,sign" {
		t.Fatalf("asked %s", got)
	}
}

// The device key's owner who could not be asked, the app not in front, stops the login the same way:
// no password is asked of an app in the background, and Dial says why (the iPhone, 2026-11-27).
func TestADeviceKeyOwnerNotAskedStopsTheLogin(t *testing.T) {
	device, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&device.PublicKey)
	s := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}, Password: "pw"}).Start(t)
	d := &Dialer{KnownHosts: &KnownHosts{}, Keys: Keys{Device: devicePub}}
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}, device: device, away: true}
	_, err := d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if !errors.Is(err, ErrNotInFront) {
		t.Fatalf("Dial = %v", err)
	}
	if got := strings.Join(p.questions(), ","); got != "hostkey,sign" {
		t.Fatalf("asked %s", got)
	}
}

// A key file's passphrase turned down stops the login the same way.
func TestAPassphraseTurnedDownStopsTheLogin(t *testing.T) {
	dir := t.TempDir()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	pub := writeKey(t, dir, "id_ecdsa", key, "secret")
	s := (&sshtest.Server{Keys: []ssh.PublicKey{pub}, Password: "pw"}).Start(t)
	hop := hopTo(s, "u")
	hop.IdentityFiles = []string{filepath.Join(dir, "id_ecdsa")}
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	_, err := (&Dialer{KnownHosts: &KnownHosts{}}).Dial(ctx(t), []Hop{hop}, p)
	if !errors.Is(err, ErrCancelled) {
		t.Fatalf("Dial = %v", err)
	}
	if got := strings.Join(p.questions(), ","); got != "hostkey,passphrase:id_ecdsa" {
		t.Fatalf("asked %s", got)
	}
}

func TestAPasswordLoginThenTheDeviceKey(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	device, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&device.PublicKey)
	d := &Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(t.TempDir(), "kh")}, Keys: Keys{Device: devicePub}}
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}, device: device}
	c, err := d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	if !c.Login.TypedOnly() {
		t.Fatal("a password login was not recorded")
	}
	// An old key of this device is taken out as the new one goes in.
	os.MkdirAll(filepath.Join(s.Home, ".ssh"), 0o700)
	os.WriteFile(filepath.Join(s.Home, ".ssh", "authorized_keys"), []byte("ssh-ed25519 OLDBLOB old-device\nssh-rsa KEEP other"), 0o600)
	line := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(devicePub))) + " sdTerm on test"
	if err := InstallKey(c, line, []string{"OLDBLOB"}); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(filepath.Join(s.Home, ".ssh", "authorized_keys"))
	if string(got) != "ssh-rsa KEEP other\n"+line+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
	// The same key under another comment (sdTerm's, before the app was SpectaShell) is not added
	// twice: it is the key that is looked for, not the line.
	renamed := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(devicePub))) + " SpectaShell on test"
	if err := InstallKey(c, renamed, nil); err != nil {
		t.Fatal(err)
	}
	c.Close()
	if again, _ := os.ReadFile(filepath.Join(s.Home, ".ssh", "authorized_keys")); string(again) != string(got) {
		t.Fatalf("the key was added again:\n%s", again)
	}
	// The next login is the device key's, with no password.
	p.mu.Lock()
	p.asked = nil
	p.mu.Unlock()
	c, err = d.Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if got := strings.Join(p.questions(), ","); got != "sign" {
		t.Fatalf("asked %s, want the device key's signature alone", got)
	}
}

func TestLinesWithOptionsAreEachInstalled(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	c, err := (&Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(t.TempDir(), "kh")}}).Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	// Two listing keys, each restricted: the field after the options is the same in both lines
	// (`list"`), so the key is what tells them apart, not the line's second field.
	var lines []string
	for range 2 {
		key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
		pub, _ := ssh.NewPublicKey(&key.PublicKey)
		line := ListingLine(strings.TrimSpace(string(ssh.MarshalAuthorizedKey(pub))) + " SpectaShell listing on test")
		if err := InstallKey(c, line, nil); err != nil {
			t.Fatal(err)
		}
		lines = append(lines, line)
	}
	// Again, under another comment: the key is there, so the line is not added twice.
	if err := InstallKey(c, lines[0]+" renamed", nil); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(filepath.Join(s.Home, ".ssh", "authorized_keys"))
	if string(got) != strings.Join(lines, "\n")+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
	// A line that is no key is refused before the host is asked anything.
	if err := InstallKey(c, "not a key", nil); err == nil {
		t.Fatal("a line with no key was installed")
	}
}

func TestAJump(t *testing.T) {
	inner := (&sshtest.Server{Password: "in"}).Start(t)
	gate := (&sshtest.Server{Password: "gate", Jumps: true}).Start(t)
	p := &prompter{trust: true, secrets: map[string]string{"password": "gate"}}
	answers := []string{"gate", "in"}
	pp := &sequencePrompter{prompter: p, passwords: answers}
	c, err := (&Dialer{KnownHosts: &KnownHosts{}}).Dial(ctx(t), []Hop{hopTo(gate, "g"), hopTo(inner, "i")}, pp)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	out, err := c.NewSession()
	if err != nil {
		t.Fatal(err)
	}
	b, err := out.Output("echo inside")
	if err != nil || strings.TrimSpace(string(b)) != "inside" {
		t.Fatalf("through the jump: %q %v", b, err)
	}
	if inner.LoginCount() != 1 || gate.LoginCount() != 1 {
		t.Fatalf("logins: gate %d, inner %d", gate.LoginCount(), inner.LoginCount())
	}
}

// sequencePrompter answers passwords in turn.
type sequencePrompter struct {
	*prompter
	passwords []string
}

func (p *sequencePrompter) Secret(ctx context.Context, host string, q Secret) (string, error) {
	if q.Kind == SecretPassword && len(p.passwords) > 0 {
		s := p.passwords[0]
		p.passwords = p.passwords[1:]
		p.note("password")
		return s, nil
	}
	return p.prompter.Secret(ctx, host, q)
}

// events records a shell's events.
type events struct {
	mu   sync.Mutex
	out  strings.Builder
	exit *keeper.Exit
	done chan error
}

func readShell(sh *Shell) *events {
	e := &events{done: make(chan error, 1)}
	go func() {
		e.done <- sh.ReadEvents(keeper.Events{
			Output:    func(b []byte) { e.mu.Lock(); e.out.Write(b); e.mu.Unlock() },
			ReplayEnd: func() {},
			Exit:      func(x keeper.Exit) { e.mu.Lock(); e.exit = &x; e.mu.Unlock() },
		})
	}()
	return e
}

func (e *events) wait(t *testing.T, what string, ok func(string) bool) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		e.mu.Lock()
		out := e.out.String()
		e.mu.Unlock()
		if ok(out) {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("timed out waiting for %s; output %q", what, out)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestShellsShareOneConnectionAndEndAsTheyShould(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	d := &Dialer{KnownHosts: &KnownHosts{}}
	pool := &Pool{}
	hops := []Hop{hopTo(s, "u")}
	dial := func(ctx context.Context) (*Client, error) { return d.Dial(ctx, hops, p) }

	// Two terminals open at once: one login.
	type opened struct {
		sh  *Shell
		err error
	}
	results := make(chan opened, 2)
	for i := 0; i < 2; i++ {
		go func() {
			c, release, err := pool.Get(ctx(t), RouteKey(hops), dial)
			if err != nil {
				results <- opened{err: err}
				return
			}
			sh, err := OpenShell(c, release, ShellOptions{Columns: 70, Rows: 20,
				Env: map[string]string{"LANG": "ko_KR.UTF-8", "TERM_PROGRAM": "sdTerm"}})
			results <- opened{sh, err}
		}()
	}
	a, b := <-results, <-results
	if a.err != nil || b.err != nil {
		t.Fatal(a.err, b.err)
	}
	if got := strings.Join(p.questions(), ","); got != "hostkey,password" || s.LoginCount() != 1 {
		t.Fatalf("asked %s, %d logins; want one", got, s.LoginCount())
	}
	ea, eb := readShell(a.sh), readShell(b.sh)
	_ = a.sh.Input([]byte("echo lang=$LANG term=$TERM program=$TERM_PROGRAM\n"))
	ea.wait(t, "the environment", func(o string) bool {
		return strings.Contains(o, "lang=ko_KR.UTF-8 term=xterm-256color program=sdTerm")
	})
	_ = a.sh.Resize(90, 30)
	_ = a.sh.Input([]byte("stty size\n"))
	ea.wait(t, "the new size", func(o string) bool { return strings.Contains(o, "30 90") })

	// One shell exits: its exit ends it, and the connection stays for the other.
	_ = a.sh.Input([]byte("exit 7\n"))
	if err := <-ea.done; err == nil || ea.exit == nil || ea.exit.Code != 7 {
		t.Fatalf("exit = %+v, %v", ea.exit, err)
	}
	a.sh.Close()
	_ = b.sh.Input([]byte("echo still\n"))
	eb.wait(t, "the other shell", func(o string) bool { return strings.Contains(o, "still") })

	// The network goes: the shell is lost, not ended, and the pool forgets the connection.
	s.DropAll()
	select {
	case err := <-eb.done:
		if err == nil || eb.exit != nil {
			t.Fatalf("a dropped connection: exit %+v, err %v", eb.exit, err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("the dropped connection was not noticed")
	}
	b.sh.Close()
	c, release, err := pool.Get(ctx(t), RouteKey(hops), dial)
	if err != nil {
		t.Fatal(err)
	}
	release()
	_ = c
	if s.LoginCount() != 2 {
		t.Fatalf("logins = %d, want a new connection after the drop", s.LoginCount())
	}
}

func TestRoute(t *testing.T) {
	home := t.TempDir()
	sshDir := filepath.Join(home, ".ssh")
	os.MkdirAll(sshDir, 0o700)
	os.WriteFile(filepath.Join(sshDir, "id_ed25519"), []byte("x"), 0o600)
	os.WriteFile(filepath.Join(sshDir, "config"), []byte(`Host box
    HostName 10.0.0.2
    User admin
    Port 2200
    ProxyJump gate,admin@mid:2222
Host gate
    HostName gate.example.com
    IdentityFile ~/.ssh/gate_%r
    IdentityAgent none
Host mid
    ProxyJump ignored
Host direct
    ProxyCommand nc %h %p
`), 0o600)
	book, err := sshconfig.Load(filepath.Join(sshDir, "config"), home)
	if err != nil {
		t.Fatal(err)
	}
	env := Env{Book: book, Home: home, SSHDir: sshDir, LocalUser: "me",
		Getenv: func(k string) string { return map[string]string{"SSH_AUTH_SOCK": "/agent.sock"}[k] }}
	hops, err := Route(Destination{Host: "box"}, env)
	if err != nil {
		t.Fatal(err)
	}
	var labels []string
	for _, h := range hops {
		labels = append(labels, h.Label()+"="+h.Address())
	}
	want := "me@gate=gate.example.com:22 admin@mid:2222=mid:2222 admin@box:2200=10.0.0.2:2200"
	if got := strings.Join(labels, " "); got != want {
		t.Fatalf("route %s, want %s", got, want)
	}
	if g := hops[0]; g.Agent != "" || len(g.IdentityFiles) != 1 || g.IdentityFiles[0] != sshDir+"/gate_me" {
		t.Fatalf("gate: %+v", g)
	}
	if b := hops[2]; b.Agent != "/agent.sock" || len(b.IdentityFiles) != 1 || b.KnownHostsName != "[10.0.0.2]:2200" {
		t.Fatalf("box: %+v", b)
	}
	// Overrides, and a host not in the book.
	hops, _ = Route(Destination{Host: "root@box", Port: 22, Jump: "none"}, env)
	if len(hops) != 1 || hops[0].Label() != "root@box" || hops[0].KnownHostsName != "10.0.0.2" {
		t.Fatalf("overrides: %+v", hops)
	}
	hops, _ = Route(Destination{Host: "direct"}, env)
	if len(hops) != 1 || hops[0].ProxyCommand != "nc direct 22" {
		t.Fatalf("proxy command: %+v", hops)
	}
	// A loop of jumps is refused.
	os.WriteFile(filepath.Join(sshDir, "config"), []byte("Host a\n    ProxyJump b\nHost b\n    ProxyJump a\n"), 0o600)
	book, _ = sshconfig.Load(filepath.Join(sshDir, "config"), home)
	env.Book = book
	if _, err := Route(Destination{Host: "a"}, env); err == nil {
		t.Fatal("a loop of jumps was taken")
	}
}
