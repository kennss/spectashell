// hosts_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: terminals on hosts driven as the app drives them (hosts.go), against the test SSH server
// (sshtest): a host from ~/.ssh/config opened, its key asked about, its password asked, the device
// key put on it with the user's yes, and the app told why when it could not be; a second terminal on the host asking nothing; a terminal
// closed at its password prompt going away with its question withdrawn; the host book listed; and
// the trusted host keys sent to the app as they change, and taken from it (06-SYNC.md §1).

//go:build unix

package bus

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// startWithSSH starts the core with an SSH folder whose config names box and wall, a known_hosts
// file and a device key.
func (a *app) startWithSSH(box, wall *sshtest.Server) (deviceLine string) {
	a.t.Helper()
	return a.startWithSSHAndKeepers(box, wall, "", "")
}

// startWithSSHAndKeepers is startWithSSH with the keepers for hosts (Start.host_keepers) of build.
func (a *app) startWithSSHAndKeepers(box, wall *sshtest.Server, keepers, build string) (deviceLine string) {
	a.t.Helper()
	home := a.t.TempDir()
	sshDir := filepath.Join(home, ".ssh")
	os.MkdirAll(sshDir, 0o700)
	config := fmt.Sprintf("Host box\n    HostName 127.0.0.1\n    Port %d\n    User u\n"+
		"Host wall\n    HostName 127.0.0.1\n    Port %d\n    User w\nHost *\n    IdentityAgent none\n", box.Port(), wall.Port())
	os.WriteFile(filepath.Join(sshDir, "config"), []byte(config), 0o600)
	if a.device == nil {
		a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	}
	a.knownHosts = filepath.Join(home, "known_hosts")
	pub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	deviceLine = strings.TrimSpace(string(ssh.MarshalAuthorizedKey(pub))) + " sdTerm on test"
	listingLine := ""
	if a.listing != nil {
		lpub, _ := ssh.NewPublicKey(&a.listing.PublicKey)
		listingLine = strings.TrimSpace(string(ssh.MarshalAuthorizedKey(lpub))) + " SpectaShell listing on test"
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Start{Start: &cpb.Start{
		AppName: "sdTerm", AppVersion: "0.0-test", PreferredLanguages: []string{"en-KR"},
		SshDir: sshDir, KnownHosts: a.knownHosts, DeviceKey: deviceLine, ListingKey: listingLine,
		HostKeepers: keepers, Build: build, DeviceName: "Test Mac", DeviceId: "test-mac-id",
		DeviceHome: a.deviceHome, DeviceDownloads: a.deviceHome,
	}}})
	a.find("Ready", func(m *cpb.CoreToApp) bool { return m.GetReady() != nil })
	// As the app does before any terminal opens: no host here is a team's someone else shares.
	if !a.teamHostsLater {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{Complete: true}}})
	}
	return deviceLine
}

// question waits for the n-th question (from 1) and returns it.
func (a *app) question(n int, what string) *cpb.Question {
	a.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		a.mu.Lock()
		seen := 0
		for _, m := range a.messages {
			if q := m.GetQuestion(); q != nil {
				if seen++; seen == n {
					a.mu.Unlock()
					return q
				}
			}
		}
		a.mu.Unlock()
		if time.Now().After(deadline) {
			a.t.Fatalf("timed out waiting for %s%s", what, a.diagnosis())
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func (a *app) countQuestions() int {
	a.mu.Lock()
	defer a.mu.Unlock()
	n := 0
	for _, m := range a.messages {
		if m.GetQuestion() != nil {
			n++
		}
	}
	return n
}

// signs answers every SignQuestion with the app's keys, as the app does: the device key's with its
// signature, counted in deviceSigns; the listing key's too. It runs until the test ends.
func (a *app) signs() (deviceSigns *atomic.Int32) {
	deviceSigns = &atomic.Int32{}
	done := make(chan struct{})
	a.t.Cleanup(func() { close(done) })
	go func() {
		answered := map[uint64]bool{}
		for {
			select {
			case <-done:
				return
			case <-time.After(10 * time.Millisecond):
			}
			a.mu.Lock()
			var asked []*cpb.Question
			for _, m := range a.messages {
				if q := m.GetQuestion(); q.GetSign() != nil && !answered[q.GetId()] {
					answered[q.GetId()] = true
					asked = append(asked, q)
				}
			}
			a.mu.Unlock()
			for _, q := range asked {
				key := a.device
				if q.GetSign().GetListing() {
					key = a.listing
				} else {
					deviceSigns.Add(1)
				}
				a.signWith(key, q)
			}
		}
	}()
	return deviceSigns
}

// signWith answers the SignQuestion q with key's signature, as the app does: P-256's raw r and s.
func (a *app) signWith(key *ecdsa.PrivateKey, q *cpb.Question) {
	digest := sha256.Sum256(q.GetSign().GetData())
	r, s, err := ecdsa.Sign(rand.Reader, key, digest[:])
	if err != nil {
		a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Cancel{Cancel: true}})
		return
	}
	raw := make([]byte, 64)
	r.FillBytes(raw[:32])
	s.FillBytes(raw[32:])
	a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Signature{Signature: raw}})
}

func (a *app) answer(id uint64, answer *cpb.Answer) {
	answer.Id = id
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Answer{Answer: answer}})
}

func openHost(id uint64, host string) *cpb.AppToCore {
	return &cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal: &pb.TerminalOpen{TerminalId: id, Columns: 60, Rows: 20}, Destination: &cpb.Destination{Host: host}}}}
}

// The user said yes to putting the device key on the host, and it could not go there: the app is
// told why, so it can say so — a failure only logged left the next login asking for the password
// again with no word of why (2026-10-29). The terminal opens either way.
func TestADeviceKeyThatCouldNotGoOnTheHostIsSaidSo(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	// ~/.ssh a file, not a folder: the install script cannot make authorized_keys.
	if err := os.WriteFile(filepath.Join(box.Home, ".ssh"), []byte("not a folder"), 0o600); err != nil {
		t.Fatal(err)
	}
	a := newApp(t)
	a.startWithSSH(box, (&sshtest.Server{Password: "never-typed"}).Start(t))
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	q := a.question(3, "the device key question")
	if q.GetInstallKey() == nil {
		t.Fatalf("third question = %v", q)
	}
	a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	told := a.find("DeviceKeyInstalled", func(m *cpb.CoreToApp) bool { return m.GetDeviceKeyInstalled() != nil })
	if k := told.GetDeviceKeyInstalled(); k.GetTerminalId() != 1 || k.GetError() == "" {
		t.Fatalf("DeviceKeyInstalled = %v, want its error", k)
	}
}

func TestATerminalOnAHost(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	wall := (&sshtest.Server{Password: "never-typed"}).Start(t)
	a := newApp(t)
	device := a.startWithSSH(box, wall)

	a.send(openHost(1, "box"))
	q := a.question(1, "the host key question")
	if q.GetHostKey() == nil || q.GetTerminalId() != 1 || q.GetHost() != fmt.Sprintf("u@box:%d", box.Port()) ||
		!strings.HasPrefix(q.GetHostKey().GetFingerprint(), "SHA256:") {
		t.Fatalf("first question = %v", q)
	}
	a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	q = a.question(2, "the password question")
	if q.GetSecret().GetKind() != cpb.SecretQuestion_KIND_PASSWORD {
		t.Fatalf("second question = %v", q)
	}
	a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	q = a.question(3, "the device key question")
	if q.GetInstallKey() == nil {
		t.Fatalf("third question = %v", q)
	}
	a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	opened := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	if opened.GetKeeperId() != "" {
		t.Fatalf("Opened = %v: a shell on a host has no keeper", opened)
	}
	// The machine, the same by any address: the test server is this Mac, named by its hardware UUID's digest.
	if out, err := exec.Command("sh", "-c", `ioreg -rd1 -c IOPlatformExpertDevice | sed -n 's/.*"IOPlatformUUID" = "\(.*\)"/\1/p'`).Output(); err == nil &&
		strings.TrimSpace(string(out)) != "" {
		if want := machineDigest(string(out)); opened.GetHostMachine() != want {
			t.Fatalf("host machine %q, want %q", opened.GetHostMachine(), want)
		}
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: "echo on-$((40+2)) $TERM_PROGRAM\n"}}}})
	a.waitScreen(1, "on-42 sdTerm")
	keys, _ := os.ReadFile(filepath.Join(box.Home, ".ssh", "authorized_keys"))
	if strings.TrimSpace(string(keys)) != device {
		t.Fatalf("authorized_keys = %q, want the device key", keys)
	}
	// The app is told, for the Keys screen's list of the hosts the key is on.
	installed := a.find("DeviceKeyInstalled", func(m *cpb.CoreToApp) bool { return m.GetDeviceKeyInstalled() != nil })
	if k := installed.GetDeviceKeyInstalled(); k.GetTerminalId() != 1 || k.GetHost() != fmt.Sprintf("u@box:%d", box.Port()) {
		t.Fatalf("DeviceKeyInstalled = %v", k)
	}

	// A second terminal on the host shares the connection: nothing is asked.
	a.send(openHost(2, "box"))
	a.find("Opened 2", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 2 })
	if n := a.countQuestions(); n != 3 || box.LoginCount() != 1 {
		t.Fatalf("%d questions and %d logins after the second terminal", n, box.LoginCount())
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
	a.find("Closed 1", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 1 })
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 2,
		Kind: &pb.TerminalInput_Text{Text: "echo second-still\n"}}}})
	a.waitScreen(2, "second-still")

	// Closed at its password prompt: the question is withdrawn and the terminal goes.
	a.send(openHost(3, "wall"))
	q = a.question(4, "wall's host key question")
	a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	q = a.question(5, "wall's password question")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 3}}})
	a.find("the withdrawn question", func(m *cpb.CoreToApp) bool {
		return m.GetQuestionWithdrawn().GetId() == q.GetId()
	})
	a.find("Closed 3", func(m *cpb.CoreToApp) bool { return m.GetClosed().GetTerminalId() == 3 })

	// The host book.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListHosts{ListHosts: &cpb.ListHosts{}}})
	hosts := a.find("Hosts", func(m *cpb.CoreToApp) bool { return m.GetHosts() != nil }).GetHosts()
	if len(hosts.GetHosts()) != 2 || hosts.GetHosts()[0].GetAlias() != "box" || hosts.GetHosts()[0].GetUser() != "u" {
		t.Fatalf("Hosts = %v", hosts)
	}

	// A file picked to import hosts from (the iPad has no ~/.ssh): read where it is, its Include
	// relative to its folder, each host with the hosts to go through, the answer naming its request.
	picked := t.TempDir()
	os.WriteFile(filepath.Join(picked, "more"), []byte("Host db\n  HostName 10.0.0.9\n  ProxyJump bastion\n"), 0o600)
	os.WriteFile(filepath.Join(picked, "config"), []byte("Host web\n  HostName web.example\n  User deploy\n  Port 2200\n"+
		"Include more\n"), 0o600)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListHosts{ListHosts: &cpb.ListHosts{Path: filepath.Join(picked, "config"),
		RequestId: 7}}})
	hosts = a.find("Hosts 7", func(m *cpb.CoreToApp) bool { return m.GetHosts().GetRequestId() == 7 }).GetHosts()
	got := []string{}
	for _, h := range hosts.GetHosts() {
		got = append(got, h.GetAlias()+" "+h.GetUser()+"@"+h.GetHostName()+":"+h.GetPort()+" via "+h.GetProxyJump())
	}
	if want := "web deploy@web.example:2200 via ,db @10.0.0.9: via bastion"; strings.Join(got, ",") != want || hosts.GetError() != "" {
		t.Fatalf("Hosts 7 = %q, %q; want %q", got, hosts.GetError(), want)
	}
}

// trustedKeys waits for the n-th TrustedHostKeys (from 1) and returns its keys as "host key" lines,
// and the request it answers.
func (a *app) trustedKeys(n int) ([]string, uint64) {
	a.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		a.mu.Lock()
		seen := 0
		for _, m := range a.messages {
			if k := m.GetTrustedHostKeys(); k != nil {
				if seen++; seen == n {
					a.mu.Unlock()
					var out []string
					for _, key := range k.GetKeys() {
						out = append(out, key.GetHost()+" "+key.GetKey())
					}
					return out, k.GetRequestId()
				}
			}
		}
		a.mu.Unlock()
		if time.Now().After(deadline) {
			a.t.Fatalf("timed out waiting for TrustedHostKeys %d", n)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestTrustedHostKeysGoToTheAppAndComeFromIt(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	if got, request := a.trustedKeys(1); len(got) != 0 || request != 0 {
		t.Fatalf("after Ready: %v %d", got, request)
	}
	// The user trusts box's key: the app is told.
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	boxLine := fmt.Sprintf("[127.0.0.1]:%d %s", box.Port(), authorizedKey(box.HostKeys[0].PublicKey()))
	if got, request := a.trustedKeys(2); len(got) != 1 || got[0] != boxLine || request != 0 {
		t.Fatalf("after trusting box: %v %d, want %q", got, request, boxLine)
	}
	// Another device trusted wall's: it is added, and wall is opened without the question.
	wallKey := &cpb.TrustedHostKey{Host: fmt.Sprintf("[127.0.0.1]:%d", wall.Port()),
		Key: authorizedKey(wall.HostKeys[0].PublicKey())}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_TrustHostKeys{TrustHostKeys: &cpb.TrustHostKeys{
		Keys: []*cpb.TrustedHostKey{wallKey}, RequestId: 7}}})
	if got, request := a.trustedKeys(3); len(got) != 2 || got[1] != wallKey.Host+" "+wallKey.Key || request != 7 {
		t.Fatalf("after trusting wall's from another device: %v %d", got, request)
	}
	asked := a.countQuestions()
	a.send(openHost(2, "wall"))
	if q := a.question(asked+1, "wall's password question"); q.GetSecret() == nil {
		t.Fatalf("wall asked %v, want its password", q)
	}
	// Forgotten on another device: one key goes, box's stays.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ForgetHostKey{ForgetHostKey: &cpb.ForgetHostKey{
		Host: wallKey.Host, Key: wallKey.Key, RequestId: 8}}})
	if got, request := a.trustedKeys(4); len(got) != 1 || got[0] != boxLine || request != 8 {
		t.Fatalf("after forgetting wall's key: %v %d", got, request)
	}
	// A request that changes nothing is answered too.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ForgetHostKey{ForgetHostKey: &cpb.ForgetHostKey{
		Host: wallKey.Host, RequestId: 9}}})
	if got, request := a.trustedKeys(5); len(got) != 1 || request != 9 {
		t.Fatalf("after forgetting nothing: %v %d", got, request)
	}
}

// A folder a shell on a host reports (OSC 7) under the host's own name is its working directory,
// so its prompts carry it and printed paths are looked up there; the host's name is read from the
// host, not taken from this machine (2026-10-23: no path on a host was ever underlined); and the
// host's system and home come with Opened, for its kind and its folders written from ~.
// A machine's id is named by a digest: the same for the same id, another for another, never the id.
func TestAMachineIsNamedByADigestOfItsID(t *testing.T) {
	id := "4666c19741d3b064d663219269aaa7cc"
	d := machineDigest(id + "\n")
	if d == "" || d != machineDigest(id) || d == machineDigest("5666c19741d3b064d663219269aaa7cc") || strings.Contains(d, id) {
		t.Fatalf("digest %q", d)
	}
	if machineDigest(" \n") != "" {
		t.Fatal("no id is named")
	}
}

func TestAHostsOwnFolderIsTheTerminals(t *testing.T) {
	bin := t.TempDir()
	os.WriteFile(filepath.Join(bin, "uname"), []byte("#!/bin/sh\nif [ \"$1\" = -s ]; then echo Linux; else echo box-host; fi\n"), 0o755)
	box := (&sshtest.Server{Password: "pw", Env: []string{"PATH=" + bin + ":/usr/bin:/bin"}}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	opened := a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 }).GetOpened()
	if opened.GetHostSystem() != "Linux" {
		t.Fatalf("host system %q, want the host's own (Linux)", opened.GetHostSystem())
	}
	if opened.GetHostHome() != strings.TrimRight(box.Home, "/") {
		t.Fatalf("host home %q, want the login's own (%s)", opened.GetHostHome(), box.Home)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Input{Input: &pb.TerminalInput{TerminalId: 1,
		Kind: &pb.TerminalInput_Text{Text: `printf '\033]7;file://elsewhere/far\007\033]7;file://box-host/srv/proj\007'` + "\n"}}}})
	ev := a.find("the working directory", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 1 && m.GetEvent().GetWorkingDirectory() != ""
	})
	if got := ev.GetEvent().GetWorkingDirectory(); got != "/srv/proj" {
		t.Fatalf("working directory %q, want the host's own /srv/proj (not elsewhere's /far)", got)
	}
}

// A quiet listing asks nothing: a host that needs a password answers with an error instead, so the
// Hosts view never starts a login by being shown.
func TestAQuietListingAsksNothing(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListKept{ListKept: &cpb.ListKept{RequestId: 4, Quiet: true,
		Destination: &cpb.Destination{Host: "box"}}}})
	kept := a.find("KeptOnHost", func(m *cpb.CoreToApp) bool { return m.GetKeptOnHost().GetRequestId() == 4 }).GetKeptOnHost()
	if kept.GetError() == "" || a.countQuestions() != 0 {
		t.Fatalf("a quiet listing answered %v after %d questions", kept, a.countQuestions())
	}
}
