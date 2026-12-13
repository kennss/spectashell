// otherkeys_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-12-13
//
// Purpose: HostKeys driven as the app drives it (otherkeys.go, Docs/design/07-TEAMS.md §1), against
// the test SSH server: a member's tagged key goes on a host this device logs in to with its own
// key, is read back with its tags, and comes off; this device's own key stays whatever the app
// asks; and a host of a team someone else shares gets no key by itself, nor any host before the app
// has said its teams' hosts. The keys of the user's devices taken off their hosts (SetRevokedKeys,
// 06-SYNC.md §1) come off a host at a login, a team's too, and over a login already open; a device
// whose own key is revoked puts none on until it has new keys. The user's other devices' login keys go
// on a host this device logs in to, and come off, by OwnDevicesOnHost; never a revoked one, nor on a
// team's host someone else shares; and a pane on a host that does not hold this device's key is told
// so (DeviceKeyRefused), before its open fails (2026-11-27).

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
	"golang.org/x/crypto/ssh/knownhosts"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshc"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// hostKeysDone waits for the answer to HostKeys request id.
func (a *app) hostKeysDone(id uint64) *cpb.HostKeysDone {
	a.t.Helper()
	return a.find("HostKeysDone", func(m *cpb.CoreToApp) bool { return m.GetHostKeysDone().GetRequestId() == id }).GetHostKeysDone()
}

func TestAMembersKeyGoesOnAHostAndComesOffAndThisDevicesStays(t *testing.T) {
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
	// The device's own key, tagged by hand as a member's: still never taken off.
	ownLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(devicePub))) + " SpectaShell on Test-Mac " +
		sshc.MemberTags("T", "_kennt", "MAC", "login")
	os.WriteFile(file, []byte(ownLine+"\n"), 0o600)

	robinKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	robinPub, _ := ssh.NewPublicKey(&robinKey.PublicKey)
	robin := base64.StdEncoding.EncodeToString(robinPub.Marshal())
	robinLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(robinPub))) + " SpectaShell team GPU Lab: Robin on iPad " +
		sshc.MemberTags("T", "_robin", "IPAD", "login")
	dest := &cpb.Destination{Host: "box"}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_HostKeys{HostKeys: &cpb.HostKeys{RequestId: 1, Destination: dest, Team: "T",
		Add: []string{robinLine}, Check: []string{robin, own}}}})
	done := a.hostKeysDone(1)
	if done.GetError() != "" || !slices.Equal(done.GetPresent(), []string{robin, own}) || len(done.GetTagged()) != 2 ||
		done.GetTagged()[1].GetMember() != "_robin" || done.GetTagged()[1].GetDevice() != "IPAD" ||
		done.GetTagged()[1].GetKind() != "login" || done.GetTagged()[1].GetBlob() != robin {
		t.Fatalf("after adding: %v", done)
	}

	// Robin is taken off; this device's own key, asked for too, stays.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_HostKeys{HostKeys: &cpb.HostKeys{RequestId: 2, Destination: dest, Team: "T",
		RemoveMembers: []string{"_robin", "_kennt"}, RemoveTagged: []string{own}, Check: []string{robin, own}}}})
	if done := a.hostKeysDone(2); done.GetError() != "" || !slices.Equal(done.GetPresent(), []string{own}) {
		t.Fatalf("after removing: %v", done)
	}
	if got, _ := os.ReadFile(file); string(got) != ownLine+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
}

// A lost device's keys come off a host by RemoveKeys (06-SYNC.md §1): its login line and its
// listing line, whatever their comments; this device's own key, asked for too, stays.
func TestALostDevicesKeysComeOffAHostAndThisDevicesStays(t *testing.T) {
	a := newApp(t)
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}}).Start(t)
	a.startWithSSH(box, box)
	a.signs()
	go func() {
		q := a.question(1, "the host key")
		a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	}()
	own := base64.StdEncoding.EncodeToString(devicePub.Marshal())
	ownLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(devicePub))) + " SpectaShell on Test-Mac"
	lostKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	lostPub, _ := ssh.NewPublicKey(&lostKey.PublicKey)
	lost := base64.StdEncoding.EncodeToString(lostPub.Marshal())
	listingKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	listingPub, _ := ssh.NewPublicKey(&listingKey.PublicKey)
	listing := base64.StdEncoding.EncodeToString(listingPub.Marshal())
	file := filepath.Join(box.Home, ".ssh", "authorized_keys")
	os.MkdirAll(filepath.Dir(file), 0o700)
	os.WriteFile(file, []byte(ownLine+"\n"+strings.TrimSpace(string(ssh.MarshalAuthorizedKey(lostPub)))+" SpectaShell on iPad\n"+
		sshc.ListingLine(strings.TrimSpace(string(ssh.MarshalAuthorizedKey(listingPub)))+" SpectaShell listing on iPad")+"\n"), 0o600)

	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_RemoveKeys{RemoveKeys: &cpb.RemoveKeys{RequestId: 7,
		Destination: &cpb.Destination{Host: "box"}, Blobs: []string{lost, listing, own}}}})
	done := a.find("KeysRemoved", func(m *cpb.CoreToApp) bool { return m.GetKeysRemoved().GetRequestId() == 7 }).GetKeysRemoved()
	if done.GetError() != "" || done.GetRemoved() != 2 {
		t.Fatalf("KeysRemoved = %v", done)
	}
	if got, _ := os.ReadFile(file); string(got) != ownLine+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
}

// The account of a host of a team someone else shares (SetTeamHosts) gets nothing in its
// authorized_keys by itself, whatever name it is reached by: a login with a password is not offered
// the device key, and no listing key goes on over the connection, now or when more arrive
// (SetListingKeys). Only the team's owner changes who may log in there.
func TestATeamHostSomeoneElseSharesGetsNoKeyByItself(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, box)
	// The team's host is saved by its address; the terminal goes to the config's alias for it.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{
		Hosts: []*cpb.Destination{{Host: "127.0.0.1", User: "u", Port: uint32(box.Port())}}, Complete: true}}})
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	// The device key is offered before the terminal opens, when it is.
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	if n := a.countQuestions(); n != 2 {
		t.Fatalf("%d questions: the device key was offered", n)
	}
	routes := a.core.pool.Routes()
	if len(routes) != 1 {
		t.Fatalf("connections: %v", routes)
	}
	for route := range routes {
		a.core.mu.Lock()
		start := a.core.start
		a.core.mu.Unlock()
		if !a.core.leavesKeys(route, start) {
			t.Fatalf("%s is not left alone: no listing key may go on over it", route)
		}
	}
	if _, err := os.Stat(filepath.Join(box.Home, ".ssh", "authorized_keys")); !os.IsNotExist(err) {
		t.Fatal("authorized_keys was made")
	}

	// The same host no longer a team's: the next login offers the key again. The core handles the
	// app's messages in order, so the answer to a pattern checked after it says it was handled.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{Complete: true}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_CheckPattern{CheckPattern: &cpb.CheckPattern{RequestId: 9, Pattern: "x"}}})
	a.find("PatternChecked", func(m *cpb.CoreToApp) bool { return m.GetPatternChecked().GetRequestId() == 9 })
	for route := range routes {
		a.core.mu.Lock()
		start := a.core.start
		a.core.mu.Unlock()
		if a.core.leavesKeys(route, start) {
			t.Fatalf("%s is still left alone", route)
		}
	}
}

// Until the app has said its teams' hosts whole, every host's keys are left alone: a pane restored at
// launch that connects before SetTeamHosts — to what may be a teammate's account — is not offered the
// device key after its password, and gets no listing key over a key's login; the listing keys go on
// once the hosts are said and the host is not one of them.
func TestAPaneRestoredBeforeTheTeamsHostsAreKnownPutsNoKey(t *testing.T) {
	// A password's login: no device key offered.
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.teamHostsLater = true
	a.startWithSSH(box, box)
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	if n := a.countQuestions(); n != 2 {
		t.Fatalf("%d questions: the device key was offered before the teams' hosts were known", n)
	}

	// A key's login: no listing key until the hosts are said, then it goes on over the same connection.
	_, runtimeDir := testKeepers(t)
	b := newApp(t)
	b.teamHostsLater = true
	b.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	b.listing, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&b.device.PublicKey)
	keyed := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}, Env: []string{"SPECTASHELL_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	b.startWithSSHAndKeepers(keyed, keyed, hostKeepers(t, "test-build"), "test-build")
	b.signs()
	os.WriteFile(b.knownHosts, []byte(knownhosts.Line([]string{knownhosts.Normalize(keyed.Addr)},
		keyed.HostKeys[0].PublicKey())+"\n"), 0o600)
	b.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OpenHost{OpenHost: &cpb.OpenHost{
		Terminal:    &pb.TerminalOpen{TerminalId: 1, Columns: 60, Rows: 20},
		Destination: &cpb.Destination{Host: "box", Keeper: true}}}})
	b.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	// Nothing was started that could put it on: the login left the keys alone, so none is on.
	listingPub, _ := ssh.NewPublicKey(&b.listing.PublicKey)
	keys, _ := os.ReadFile(filepath.Join(keyed.Home, ".ssh", "authorized_keys"))
	if lineWith(string(keys), strings.Fields(string(ssh.MarshalAuthorizedKey(listingPub)))[1]) != "" {
		t.Fatalf("a listing key went on before the teams' hosts were known:\n%s", keys)
	}
	// A list that is not whole yet (iCloud not read: offline, or a device new to the team) holds them
	// still.
	b.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{}}})
	b.send(&cpb.AppToCore{Kind: &cpb.AppToCore_CheckPattern{CheckPattern: &cpb.CheckPattern{RequestId: 9, Pattern: "x"}}})
	b.find("PatternChecked", func(m *cpb.CoreToApp) bool { return m.GetPatternChecked().GetRequestId() == 9 })
	b.core.listingPuts.Wait()
	keys, _ = os.ReadFile(filepath.Join(keyed.Home, ".ssh", "authorized_keys"))
	if lineWith(string(keys), strings.Fields(string(ssh.MarshalAuthorizedKey(listingPub)))[1]) != "" {
		t.Fatalf("a listing key went on before the teams' hosts were whole:\n%s", keys)
	}
	b.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{Complete: true}}})
	waitListingLine(t, keyed.Home, listingPub)
}

// The listing keys held back until the app says its teams' hosts are judged by that list when it
// comes: they go on a host of the user's own over its open connection, and not on one the list names
// as a host of a team someone else shares.
func TestListingKeysHeldBackAreJudgedByTheTeamsHostsWhenTheyCome(t *testing.T) {
	a := newApp(t)
	a.teamHostsLater = true
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	a.listing, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	team := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}}).Start(t)
	own := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}}).Start(t)
	a.startWithSSH(team, own) // "box" is the team's host, "wall" the user's own
	a.signs()
	known := ""
	for _, s := range []*sshtest.Server{team, own} {
		known += knownhosts.Line([]string{knownhosts.Normalize(s.Addr)}, s.HostKeys[0].PublicKey()) + "\n"
	}
	os.WriteFile(a.knownHosts, []byte(known), 0o600)
	a.send(openHost(1, "box"))
	a.find("Opened 1", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	a.send(openHost(2, "wall"))
	a.find("Opened 2", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 2 })

	// The list names box, by its address and user rather than the config's alias.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{
		Hosts: []*cpb.Destination{{Host: "127.0.0.1", User: "u", Port: uint32(team.Port())}}, Complete: true}}})
	// Handled in order: once the pattern is answered, every put the list set off has started, and
	// the core counts them.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_CheckPattern{CheckPattern: &cpb.CheckPattern{RequestId: 9, Pattern: "x"}}})
	a.find("PatternChecked", func(m *cpb.CoreToApp) bool { return m.GetPatternChecked().GetRequestId() == 9 })
	a.core.listingPuts.Wait()

	listingPub, _ := ssh.NewPublicKey(&a.listing.PublicKey)
	blob := strings.Fields(string(ssh.MarshalAuthorizedKey(listingPub)))[1]
	ownKeys, _ := os.ReadFile(filepath.Join(own.Home, ".ssh", "authorized_keys"))
	if lineWith(string(ownKeys), blob) == "" {
		t.Fatalf("the user's own host did not get the listing key held back:\n%s", ownKeys)
	}
	teamKeys, _ := os.ReadFile(filepath.Join(team.Home, ".ssh", "authorized_keys"))
	if lineWith(string(teamKeys), blob) != "" {
		t.Fatalf("the team's host got the listing key:\n%s", teamKeys)
	}
}

// A revoked key of the user's devices comes off a host at a login, whatever its comment and
// options, a team's host someone else shares too: a lost device's keys leave the hosts that were
// off when the user took it off them, at the next login of any device (a review of 2026-10-27).
// The host's other lines stay.
func TestARevokedKeyComesOffAHostAtALoginATeamsToo(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, box)
	lostKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	lostPub, _ := ssh.NewPublicKey(&lostKey.PublicKey)
	otherKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	otherPub, _ := ssh.NewPublicKey(&otherKey.PublicKey)
	otherLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(otherPub))) + " someone's own key"
	file := filepath.Join(box.Home, ".ssh", "authorized_keys")
	os.MkdirAll(filepath.Dir(file), 0o700)
	os.WriteFile(file, []byte(sshc.ListingLine(strings.TrimSpace(string(ssh.MarshalAuthorizedKey(lostPub)))+
		" renamed by hand")+"\n"+otherLine+"\n"), 0o600)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{
		Hosts: []*cpb.Destination{{Host: "box"}}, Complete: true}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetRevokedKeys{SetRevokedKeys: &cpb.SetRevokedKeys{
		Blobs: []string{base64.StdEncoding.EncodeToString(lostPub.Marshal())}}}})

	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	off := a.find("RevokedTakenOff", func(m *cpb.CoreToApp) bool { return m.GetRevokedTakenOff() != nil }).GetRevokedTakenOff()
	if off.GetRemoved() != 1 {
		t.Fatalf("RevokedTakenOff = %v", off)
	}
	if got, _ := os.ReadFile(file); string(got) != otherLine+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
}

// A key revoked while a login is open to a host comes off over that connection, with no new login.
func TestAKeyRevokedWhileALoginIsOpenComesOffOverIt(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, box)
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })

	lostKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	lostPub, _ := ssh.NewPublicKey(&lostKey.PublicKey)
	file := filepath.Join(box.Home, ".ssh", "authorized_keys")
	os.MkdirAll(filepath.Dir(file), 0o700)
	os.WriteFile(file, []byte(strings.TrimSpace(string(ssh.MarshalAuthorizedKey(lostPub)))+" SpectaShell on iPad\n"), 0o600)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetRevokedKeys{SetRevokedKeys: &cpb.SetRevokedKeys{
		Blobs: []string{base64.StdEncoding.EncodeToString(lostPub.Marshal())}}}})
	a.find("RevokedTakenOff", func(m *cpb.CoreToApp) bool { return m.GetRevokedTakenOff().GetRemoved() == 1 })
	if got, _ := os.ReadFile(file); string(got) != "" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
	if n := a.countQuestions(); n != 3 {
		t.Fatalf("%d questions: a new login was made", n)
	}
}

// A device whose own key is revoked — taken off the hosts from another, and not given new keys yet —
// puts no key on a host: a password login is not offered the device key. Its new keys
// (SetDeviceKeys) are offered again.
func TestADeviceWhoseOwnKeyIsRevokedPutsNoKeyUntilItHasNewOnes(t *testing.T) {
	box := (&sshtest.Server{Password: "pw"}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	deviceLine := a.startWithSSH(box, wall)
	own := strings.Fields(deviceLine)[1]
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetRevokedKeys{SetRevokedKeys: &cpb.SetRevokedKeys{Blobs: []string{own}}}})
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	if n := a.countQuestions(); n != 2 {
		t.Fatalf("%d questions: the revoked device key was offered", n)
	}

	fresh, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	freshPub, _ := ssh.NewPublicKey(&fresh.PublicKey)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetDeviceKeys{SetDeviceKeys: &cpb.SetDeviceKeys{
		DeviceKey:         strings.TrimSpace(string(ssh.MarshalAuthorizedKey(freshPub))) + " SpectaShell on Test-Mac",
		RetiredDeviceKeys: []string{own}}}})
	a.send(openHost(2, "wall"))
	a.answer(a.question(3, "wall's host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(4, "wall's password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	q := a.question(5, "the new device key")
	if q.GetInstallKey().GetFingerprint() != sshc.Fingerprint(freshPub) {
		t.Fatalf("asked %v, not to put the new key on", q)
	}
}

// A revoked listing key goes on no host, though a device's list still holds it (another device that
// has not heard yet): the keys beside it go on.
func TestARevokedListingKeyGoesOnNoHost(t *testing.T) {
	a := newApp(t)
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}}).Start(t)
	a.startWithSSH(box, box)
	a.signs()
	os.WriteFile(a.knownHosts, []byte(knownhosts.Line([]string{knownhosts.Normalize(box.Addr)},
		box.HostKeys[0].PublicKey())+"\n"), 0o600)
	lostKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	lostPub, _ := ssh.NewPublicKey(&lostKey.PublicKey)
	goodKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	goodPub, _ := ssh.NewPublicKey(&goodKey.PublicKey)
	// The revoked key first: were it put on, it would be on before the good one.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetListingKeys{SetListingKeys: &cpb.SetListingKeys{Keys: []string{
		strings.TrimSpace(string(ssh.MarshalAuthorizedKey(lostPub))) + " SpectaShell listing on iPad",
		strings.TrimSpace(string(ssh.MarshalAuthorizedKey(goodPub))) + " SpectaShell listing on iPhone"}}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetRevokedKeys{SetRevokedKeys: &cpb.SetRevokedKeys{
		Blobs: []string{base64.StdEncoding.EncodeToString(lostPub.Marshal())}}}})
	a.send(openHost(1, "box"))
	waitListingLine(t, box.Home, goodPub)
	got, _ := os.ReadFile(filepath.Join(box.Home, ".ssh", "authorized_keys"))
	if lineWith(string(got), base64.StdEncoding.EncodeToString(lostPub.Marshal())) != "" {
		t.Fatalf("the revoked listing key went on:\n%s", got)
	}
}

// ownDevicesDone waits for the answer to OwnDevicesOnHost request id.
func (a *app) ownDevicesDone(id uint64) *cpb.OwnDevicesOnHostDone {
	a.t.Helper()
	return a.find("OwnDevicesOnHostDone", func(m *cpb.CoreToApp) bool {
		return m.GetOwnDevicesOnHostDone().GetRequestId() == id
	}).GetOwnDevicesOnHostDone()
}

// An iPhone's login key goes on a host the Mac logs in to, as the user lets it in there, and comes
// off; this device's own key, asked for too, stays; a revoked key is refused (06-SYNC.md §1).
func TestAnotherDevicesKeyGoesOnAHostAndComesOff(t *testing.T) {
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

	phoneKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	phonePub, _ := ssh.NewPublicKey(&phoneKey.PublicKey)
	phone := base64.StdEncoding.EncodeToString(phonePub.Marshal())
	phoneLine := strings.TrimSpace(string(ssh.MarshalAuthorizedKey(phonePub))) + " SpectaShell on iPhone-13"
	dest := &cpb.Destination{Host: "box"}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OwnDevicesOnHost{OwnDevicesOnHost: &cpb.OwnDevicesOnHost{RequestId: 1,
		Destination: dest, Add: []string{phoneLine}, Check: []string{phone, own}}}})
	if done := a.ownDevicesDone(1); done.GetError() != "" || !slices.Equal(done.GetPresent(), []string{phone, own}) {
		t.Fatalf("after adding: %v", done)
	}
	if got, _ := os.ReadFile(file); string(got) != ownLine+"\n"+phoneLine+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}

	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OwnDevicesOnHost{OwnDevicesOnHost: &cpb.OwnDevicesOnHost{RequestId: 2,
		Destination: dest, Remove: []string{phone, own}, Check: []string{phone, own}}}})
	if done := a.ownDevicesDone(2); done.GetError() != "" || !slices.Equal(done.GetPresent(), []string{own}) {
		t.Fatalf("after removing: %v", done)
	}
	if got, _ := os.ReadFile(file); string(got) != ownLine+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}

	// The iPhone taken off the user's hosts: its key goes on none again.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetRevokedKeys{SetRevokedKeys: &cpb.SetRevokedKeys{Blobs: []string{phone}}}})
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OwnDevicesOnHost{OwnDevicesOnHost: &cpb.OwnDevicesOnHost{RequestId: 3,
		Destination: dest, Add: []string{phoneLine}, Check: []string{phone}}}})
	if done := a.ownDevicesDone(3); done.GetError() == "" || len(done.GetPresent()) != 0 {
		t.Fatalf("a revoked key: %v", done)
	}
	if got, _ := os.ReadFile(file); string(got) != ownLine+"\n" {
		t.Fatalf("authorized_keys after a revoked key:\n%s", got)
	}
}

// A team's host someone else shares gets no other device's key from here: its owner says who logs in.
func TestNoOtherDevicesKeyGoesOnATeamsHostSomeoneElseShares(t *testing.T) {
	a := newApp(t)
	a.teamHostsLater = true
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	devicePub, _ := ssh.NewPublicKey(&a.device.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{devicePub}}).Start(t)
	a.startWithSSH(box, box)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SetTeamHosts{SetTeamHosts: &cpb.SetTeamHosts{Complete: true,
		Hosts: []*cpb.Destination{{Host: "box"}}}}})
	phoneKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	phonePub, _ := ssh.NewPublicKey(&phoneKey.PublicKey)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_OwnDevicesOnHost{OwnDevicesOnHost: &cpb.OwnDevicesOnHost{RequestId: 1,
		Destination: &cpb.Destination{Host: "box"},
		Add:         []string{strings.TrimSpace(string(ssh.MarshalAuthorizedKey(phonePub))) + " SpectaShell on iPhone-13"}}}})
	if done := a.ownDevicesDone(1); done.GetError() == "" {
		t.Fatalf("a team's host took another device's key: %v", done)
	}
	if n := a.countQuestions(); n != 0 {
		t.Fatalf("the host was asked %d questions", n)
	}
}

// A pane on a host that holds no key of this device's, and takes no password: the app is told the
// device key was refused, before the open fails, so the pane says how the key gets there.
func TestAPaneOnAHostWithoutThisDevicesKeyIsToldSo(t *testing.T) {
	a := newApp(t)
	a.device, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	other, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	otherPub, _ := ssh.NewPublicKey(&other.PublicKey)
	box := (&sshtest.Server{Keys: []ssh.PublicKey{otherPub}}).Start(t)
	a.startWithSSH(box, box)
	os.WriteFile(a.knownHosts, []byte(knownhosts.Line([]string{knownhosts.Normalize(box.Addr)},
		box.HostKeys[0].PublicKey())+"\n"), 0o600)
	a.send(openHost(1, "box"))
	a.find("the open failed", func(m *cpb.CoreToApp) bool {
		return m.GetEvent().GetTerminalId() == 1 && m.GetEvent().GetOpenFailed() != ""
	})
	// Told before the failure, so the pane has it when it shows the failure.
	a.mu.Lock()
	defer a.mu.Unlock()
	for _, m := range a.messages {
		if r := m.GetDeviceKeyRefused(); r.GetTerminalId() == 1 {
			if r.GetHost() == "" {
				t.Fatalf("DeviceKeyRefused = %v", r)
			}
			return
		}
		if m.GetEvent().GetTerminalId() == 1 && m.GetEvent().GetOpenFailed() != "" {
			t.Fatal("the open failed before the device key's refusal was told")
		}
	}
	t.Fatal("no DeviceKeyRefused")
}
