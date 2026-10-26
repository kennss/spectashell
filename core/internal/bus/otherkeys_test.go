// otherkeys_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-26
//
// Purpose: HostKeys driven as the app drives it (otherkeys.go, Docs/DESIGN.md §6.9), against the
// test SSH server: a teammate's key goes on a host this device logs in to with its own key, is read
// back as there, and comes off; and this device's own key stays whatever the app asks.

//go:build unix

package bus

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

	cpb "github.com/kennss/sdTerm/core/gen/sdterm/core/v1"
	"github.com/kennss/sdTerm/core/internal/sshtest"
)

// hostKeysDone waits for the answer to HostKeys request id.
func (a *app) hostKeysDone(id uint64) *cpb.HostKeysDone {
	a.t.Helper()
	return a.find("HostKeysDone", func(m *cpb.CoreToApp) bool { return m.GetHostKeysDone().GetRequestId() == id }).GetHostKeysDone()
}

func TestATeammatesKeyGoesOnAHostAndComesOffAndThisDevicesStays(t *testing.T) {
	a := newApp(t)
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}}).Start(t)
	a.startWithSSH(box, box)
	a.signs()
	go func() { // the host key, the one question this login asks
		q := a.question(1, "the host key")
		a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	}()
	own := base64.StdEncoding.EncodeToString(devicePub.Marshal())
	file := filepath.Join(box.Home, ".ssh", "authorized_keys")
	os.MkdirAll(filepath.Dir(file), 0o700)
	ownLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(devicePub))) + " SpectaShell on Test-Mac"
	os.WriteFile(file, []byte(ownLine+"\n"), 0o600)

	robinKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	robinPub, _ := ssh.NewPublicKey(&robinKey.PublicKey)
	robin := base64.StdEncoding.EncodeToString(robinPub.Marshal())
	robinLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(robinPub))) + " SpectaShell on Robins-iPad (team GPU Lab)"
	dest := &cpb.Destination{Host: "box"}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_HostKeys{HostKeys: &cpb.HostKeys{RequestId: 1, Destination: dest,
		Add: []string{robinLine}, Check: []string{robin, own}}}})
	if done := a.hostKeysDone(1); done.GetError() != "" || !slices.Equal(done.GetPresent(), []string{robin, own}) {
		t.Fatalf("after adding: %v", done)
	}

	// Robin is taken off; this device's own key, asked for too, stays.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_HostKeys{HostKeys: &cpb.HostKeys{RequestId: 2, Destination: dest,
		Remove: []string{robin, own}, Check: []string{robin, own}}}})
	if done := a.hostKeysDone(2); done.GetError() != "" || !slices.Equal(done.GetPresent(), []string{own}) {
		t.Fatalf("after removing: %v", done)
	}
	if got, _ := os.ReadFile(file); string(got) != ownLine+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
}
