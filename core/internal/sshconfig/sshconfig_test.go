// sshconfig_test.go
// Author: Kennt Kim
// Created: 2026-10-20 · Last updated: 2026-10-23
//
// Purpose: the host book (sshconfig.go): names listed from Host lines (wildcards, negations and
// `Host *` left out; one entry for a line of several names); values as ssh would take them — the
// first of each key winning across matching blocks, a `Host *` before the name's own, options
// before any block, a negated pattern, `%h`; a Match block marking what may differ; Include in
// place (globs, relative paths, `~`), whose Host lines do not end the including block; `=` and
// quotes; no file at all. Resolve: everything ssh takes to connect, IdentityFile gathered in order,
// the yes/no options, a name not in the book; and ExpandTokens.
//
// Notes:
// - Taken from SiliconDesk's host/internal/sshconfig/sshconfig_test.go on 2026-10-23.

package sshconfig

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func write(t *testing.T, path, text string) {
	t.Helper()
	os.MkdirAll(filepath.Dir(path), 0o700)
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestTheBook(t *testing.T) {
	home := t.TempDir()
	config := filepath.Join(home, ".ssh", "config")
	write(t, config, `# defaults first
Compression yes
Host gpu
    HostName 100.64.0.7
    User someone

Host *.lan !router.lan
    User admin

Host nas nas.lan
    HostName=192.168.1.5
    Port = 2222

Host * 
    User root
    Port 22

Include conf.d/*.conf
    User fromparent

Host "quoted name"
    HostName %h.example.com

Match user someone
    User matched
Host late
    User late
`)
	write(t, filepath.Join(home, ".ssh", "conf.d", "b.conf"), "Host bee\n    User bee\n")
	write(t, filepath.Join(home, ".ssh", "conf.d", "a.conf"), "Host aye\n    HostName aye.local\n")
	got, err := Read(config, home)
	if err != nil {
		t.Fatal(err)
	}
	want := []Host{
		{Alias: "gpu", User: "someone", HostName: "100.64.0.7", Port: "22"},
		// "nas" is not "*.lan": `Host *`'s user. A name that is (nas.lan) is only an alias here.
		{Alias: "nas", Aliases: []string{"nas.lan"}, User: "root", HostName: "192.168.1.5", Port: "2222"},
		{Alias: "aye", User: "root", HostName: "aye.local", Port: "22"},
		// Its own User comes after `Host *`'s in file order: ssh takes root, as shown.
		{Alias: "bee", User: "root", Port: "22"},
		{Alias: "quoted name", User: "root", HostName: "quoted name.example.com", Port: "22"},
		{Alias: "late", User: "root", Port: "22"},
	}
	if len(got) != len(want) {
		t.Fatalf("got %+v", got)
	}
	for i, w := range want {
		g := got[i]
		if g.Alias != w.Alias || g.User != w.User || g.HostName != w.HostName || g.Port != w.Port ||
			len(g.Aliases) != len(w.Aliases) {
			t.Fatalf("%d: got %+v, want %+v", i, g, w)
		}
	}
	// The negated pattern: printer.lan is *.lan's, router.lan is not.
	write(t, config, "Host printer.lan\nHost *.lan !router.lan\n    User admin\n")
	got, _ = Read(config, home)
	if len(got) != 1 || got[0].User != "admin" {
		t.Fatalf("negation %+v", got)
	}
	write(t, config, "Host router.lan\nHost *.lan !router.lan\n    User admin\n")
	if got, _ = Read(config, home); len(got) != 1 || got[0].User != "" {
		t.Fatalf("negated %+v", got)
	}
}

func TestAnIncludedHostLineDoesNotEndTheIncludingBlock(t *testing.T) {
	home := t.TempDir()
	config := filepath.Join(home, ".ssh", "config")
	write(t, config, "Host x\n    Include ~/.ssh/other\n    User xuser\n")
	write(t, filepath.Join(home, ".ssh", "other"), "Host y\n    User yuser\n")
	got, _ := Read(config, home)
	if len(got) != 2 || got[0].Alias != "x" || got[0].User != "xuser" || got[1].User != "yuser" {
		t.Fatalf("got %+v", got)
	}
}

func TestMatchMarksWhatMayDiffer(t *testing.T) {
	home := t.TempDir()
	config := filepath.Join(home, ".ssh", "config")
	write(t, config, "Match user someone\n    User other\nHost box\n    HostName 10.0.0.2\n")
	got, _ := Read(config, home)
	if len(got) != 1 || !got[0].MayDiffer || got[0].User != "" || got[0].HostName != "10.0.0.2" {
		t.Fatalf("got %+v", got)
	}
}

func TestNoFile(t *testing.T) {
	home := t.TempDir()
	if got, err := Read(filepath.Join(home, ".ssh", "config"), home); err != nil || got != nil {
		t.Fatalf("got %+v %v", got, err)
	}
}

func TestResolveTakesWhatSSHWouldToConnect(t *testing.T) {
	home := t.TempDir()
	config := filepath.Join(home, ".ssh", "config")
	write(t, config, `Host box
    HostName 10.0.0.2
    IdentityFile ~/.ssh/box_key
    IdentitiesOnly yes
    ProxyJump gate
    ForwardAgent yes
    UserKnownHostsFile ~/.ssh/a ~/.ssh/b

Host *
    IdentityFile ~/.ssh/id_%r
    IdentityAgent none
    ForwardAgent no
    ServerAliveInterval 30
`)
	b, err := Load(config, home)
	if err != nil {
		t.Fatal(err)
	}
	o := b.Resolve("box")
	if o.HostName != "10.0.0.2" || !o.IdentitiesOnly || o.ProxyJump != "gate" || !o.ForwardAgent ||
		o.IdentityAgent != "none" || o.ServerAliveInterval != "30" ||
		!slices.Equal(o.IdentityFiles, []string{"~/.ssh/box_key", "~/.ssh/id_%r"}) ||
		!slices.Equal(o.UserKnownHostsFiles, []string{"~/.ssh/a", "~/.ssh/b"}) {
		t.Fatalf("box: %+v", o)
	}
	// A name not in the book gets only Host *.
	o = b.Resolve("10.9.9.9")
	if o.HostName != "" || o.ForwardAgent || o.ProxyJump != "" || !slices.Equal(o.IdentityFiles, []string{"~/.ssh/id_%r"}) {
		t.Fatalf("other: %+v", o)
	}
}

func TestExpandTokens(t *testing.T) {
	tok := Tokens{Host: "10.0.0.2", Name: "box", Port: "22", RemoteUser: "root", LocalUser: "me", Home: "/home/me"}
	for in, want := range map[string]string{
		"~/.ssh/id_%r":       "/home/me/.ssh/id_root",
		"%d/keys/%n-%h:%p":   "/home/me/keys/box-10.0.0.2:22",
		"100%% %u %x":        "100% me %x",
		"nc %h %p":           "nc 10.0.0.2 22",
		"~":                  "/home/me",
		"/abs/~not-expanded": "/abs/~not-expanded",
	} {
		if got := ExpandTokens(in, tok); got != want {
			t.Errorf("ExpandTokens(%q) = %q, want %q", in, got, want)
		}
	}
}
