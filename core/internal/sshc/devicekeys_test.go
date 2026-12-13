// devicekeys_test.go
// Author: Kennt Kim
// Created: 2026-11-27 · Last updated: 2026-12-13
//
// Purpose: the user's other devices' login keys on a host (devicekeys.go, Docs/design/06-SYNC.md
// §1), against the test SSH server, whose home is a folder of the test's: a device's line goes on
// once, comes off by its key whatever its comment, and the device's own key stays whatever is
// asked; a line with options is refused before the host is asked anything. And a host that does
// not hold this device's key says so (LoginRefusedError.DeviceKey), so the app can say how it gets
// there.

package sshc

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"errors"
	"os"
	"slices"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/spectashell/core/internal/sshtest"
)

func TestOtherDevicesKeysGoOnAndComeOffAndThisDevicesStays(t *testing.T) {
	own, ownBlob := teammate(t, "SpectaShell on Kennts-Mac")
	byHand, byHandBlob := teammate(t, "kennt@laptop")
	c, file := login(t, own, byHand)
	phone, phoneBlob := teammate(t, "SpectaShell on iPhone-13")

	// Asked twice, it goes on once.
	present, err := DeviceKeys(c, []string{phone, phone}, nil, []string{ownBlob}, []string{phoneBlob, ownBlob, byHandBlob})
	if err != nil || !slices.Equal(present, []string{phoneBlob, ownBlob, byHandBlob}) {
		t.Fatalf("after adding: %v, %v", present, err)
	}
	got, _ := os.ReadFile(file)
	if strings.Count(string(got), phoneBlob) != 1 {
		t.Fatalf("authorized_keys:\n%s", got)
	}

	// Its line, its comment changed by hand, comes off by its key; this device's own, asked for too, stays.
	os.WriteFile(file, []byte(strings.Replace(string(got), "SpectaShell on iPhone-13", "phone, by hand", 1)), 0o600)
	present, err = DeviceKeys(c, nil, []string{phoneBlob, ownBlob}, []string{ownBlob}, []string{phoneBlob, ownBlob})
	if err != nil || !slices.Equal(present, []string{ownBlob}) {
		t.Fatalf("after removing: %v, %v", present, err)
	}
	if got, _ := os.ReadFile(file); string(got) != own+"\n"+byHand+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}

	// A line with options never reaches the host.
	if _, err := DeviceKeys(c, []string{`command="true" ` + phone}, nil, nil, nil); err == nil {
		t.Fatal("a line with options was taken")
	}
	if got, _ := os.ReadFile(file); string(got) != own+"\n"+byHand+"\n" {
		t.Fatalf("authorized_keys after a refused line:\n%s", got)
	}
}

// A host that holds another key and not this device's: the refusal says the device key was offered
// and not taken. With no device key offered, it does not.
func TestAHostWithoutThisDevicesKeySaysSo(t *testing.T) {
	device, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&device.PublicKey)
	other, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	otherPub, _ := ssh.NewPublicKey(&other.PublicKey)
	s := (&sshtest.Server{Keys: []ssh.PublicKey{otherPub}}).Start(t)

	_, err := (&Dialer{KnownHosts: &KnownHosts{}, Keys: Keys{Device: devicePub}}).Dial(ctx(t), []Hop{hopTo(s, "u")},
		&prompter{trust: true, device: device})
	var refused *LoginRefusedError
	if !errors.As(err, &refused) || !refused.DeviceKey {
		t.Fatalf("with the device key: %v", err)
	}
	_, err = (&Dialer{KnownHosts: &KnownHosts{}}).Dial(ctx(t), []Hop{hopTo(s, "u")}, &prompter{trust: true})
	if !errors.As(err, &refused) || refused.DeviceKey {
		t.Fatalf("with no device key: %v", err)
	}
}
