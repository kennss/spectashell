// otherkeys_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-26
//
// Purpose: other people's keys on a host (otherkeys.go, Docs/DESIGN.md §6.9), against the test SSH
// server, whose home is a folder of the test's: teammates' keys go on once each, under any comment,
// and come out leaving every other line; which are there is read back; and a line with options, or
// with no key, is refused before the host is asked anything.

package sshc

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"encoding/base64"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/sdTerm/core/internal/sshtest"
)

// teammate is a new key's authorized_keys line, with comment, and its blob.
func teammate(t *testing.T, comment string) (line, blob string) {
	t.Helper()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	pub, _ := ssh.NewPublicKey(&key.PublicKey)
	return strings.TrimSpace(string(ssh.MarshalAuthorizedKey(pub))) + " " + comment,
		base64.StdEncoding.EncodeToString(pub.Marshal())
}

func TestTeammatesKeysGoOnAndComeOut(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	c, err := (&Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(t.TempDir(), "kh")}}).Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	file := filepath.Join(s.Home, ".ssh", "authorized_keys")
	own, ownBlob := teammate(t, "SpectaShell on Kennts-Mac")
	os.MkdirAll(filepath.Dir(file), 0o700)
	os.WriteFile(file, []byte(own+"\n"), 0o600)

	robin, robinBlob := teammate(t, "SpectaShell on Robins-iPad (team GPU Lab)")
	mina, minaBlob := teammate(t, "SpectaShell on Minas-iPhone (team GPU Lab)")
	present, err := OtherKeys(c, []string{robin, mina}, nil, []string{robinBlob, minaBlob, ownBlob})
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(present, []string{robinBlob, minaBlob, ownBlob}) {
		t.Fatalf("present after adding: %v", present)
	}
	// Again, under another comment: the key is there, so it is not added twice.
	if _, err := OtherKeys(c, []string{strings.Replace(robin, "GPU Lab", "Lab", 1)}, nil, nil); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(file)
	if string(got) != own+"\n"+robin+"\n"+mina+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}

	// Robin leaves the host: his line goes, and every other stays.
	present, err = OtherKeys(c, nil, []string{robinBlob}, []string{robinBlob, minaBlob})
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(present, []string{minaBlob}) {
		t.Fatalf("present after removing: %v", present)
	}
	if got, _ := os.ReadFile(file); string(got) != own+"\n"+mina+"\n" {
		t.Fatalf("authorized_keys after removing:\n%s", got)
	}

	// A line with options, two keys, or none is refused, and the file is left alone.
	for _, bad := range []string{`command="ls" ` + mina, robin + "\n" + mina, "not a key"} {
		if _, err := OtherKeys(c, []string{bad}, nil, nil); err == nil {
			t.Fatalf("%q was put on", bad)
		}
	}
	if got, _ := os.ReadFile(file); string(got) != own+"\n"+mina+"\n" {
		t.Fatalf("a refused line changed the file:\n%s", got)
	}
}

func TestAHostWithNoKeysHasNone(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	c, err := (&Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(t.TempDir(), "kh")}}).Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	_, blob := teammate(t, "x")
	present, err := OtherKeys(c, nil, []string{blob}, []string{blob})
	if err != nil || len(present) != 0 {
		t.Fatalf("present %v, err %v", present, err)
	}
	if _, err := os.Stat(filepath.Join(s.Home, ".ssh", "authorized_keys")); !os.IsNotExist(err) {
		t.Fatal("taking a key out made the file")
	}
}
