// otherkeys_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-12-13
//
// Purpose: a team's members' keys on a host (otherkeys.go, Docs/design/07-TEAMS.md §1), against the
// test SSH server, whose home is a folder of the test's: members' lines go on tagged, once each,
// and are read back by their tags; a member comes out by every line tagged with them, leaving no
// line of a device replaced or a key made anew; nothing untagged, of another team or of the
// device's own key ever comes out; a listing key goes on restricted; a line with options, with no
// key or not tagged is refused before the host is asked anything; a name holding a tag's text is
// not taken for one.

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

	"github.com/kennss/spectashell/core/internal/sshtest"
)

// teammate is a new key's authorized_keys line, with comment, and its blob.
func teammate(t *testing.T, comment string) (line, blob string) {
	t.Helper()
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	pub, _ := ssh.NewPublicKey(&key.PublicKey)
	return strings.TrimSpace(string(ssh.MarshalAuthorizedKey(pub))) + " " + comment,
		base64.StdEncoding.EncodeToString(pub.Marshal())
}

// tagged is a new key's line for a member's device in team, of kind, and its blob.
func tagged(t *testing.T, team, member, device, kind, name string) (line, blob string) {
	t.Helper()
	return teammate(t, "SpectaShell team GPU Lab: "+name+" "+MemberTags(team, member, device, kind))
}

// login dials the test server with a password and fills its authorized_keys with lines.
func login(t *testing.T, lines ...string) (c *Client, file string) {
	t.Helper()
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	p := &prompter{trust: true, secrets: map[string]string{"password": "pw"}}
	c, err := (&Dialer{KnownHosts: &KnownHosts{Own: filepath.Join(t.TempDir(), "kh")}}).Dial(ctx(t), []Hop{hopTo(s, "u")}, p)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	file = filepath.Join(s.Home, ".ssh", "authorized_keys")
	if len(lines) > 0 {
		os.MkdirAll(filepath.Dir(file), 0o700)
		os.WriteFile(file, []byte(strings.Join(lines, "\n")+"\n"), 0o600)
	}
	return c, file
}

// members is who the tagged lines are, as "member/device/kind".
func members(state KeyState) []string {
	var out []string
	for _, k := range state.Tagged {
		out = append(out, k.Member+"/"+k.Device+"/"+k.Kind)
	}
	return out
}

func TestMembersKeysGoOnTaggedAndComeOutByMember(t *testing.T) {
	own, ownBlob := teammate(t, "SpectaShell on Kennts-Mac")
	byHand, _ := teammate(t, "kennt@laptop")
	c, file := login(t, own, byHand)

	robin, robinBlob := tagged(t, "T", "_robin", "D1", "login", "Robin Lee on Robin's iPad")
	robinListing, _ := tagged(t, "T", "_robin", "D1", "listing", "Robin Lee's listing on Robin's iPad")
	mina, minaBlob := tagged(t, "T", "_mina", "D2", "login", "Mina on Mina's iPhone")
	state, err := OtherKeys(c, KeyChange{Team: "T", Add: []string{robin, mina}, Listing: []string{robinListing},
		Check: []string{robinBlob, minaBlob, ownBlob}})
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(state.Present, []string{robinBlob, minaBlob, ownBlob}) {
		t.Fatalf("present after adding: %v", state.Present)
	}
	if got := members(state); !slices.Equal(got, []string{"_robin/D1/login", "_mina/D2/login", "_robin/D1/listing"}) {
		t.Fatalf("tagged after adding: %v", got)
	}
	// Again, under another comment: the key is there, so it is not added twice.
	again := strings.Replace(robin, "Robin Lee", "Robin", 1)
	if _, err := OtherKeys(c, KeyChange{Team: "T", Add: []string{again}}); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(file)
	if string(got) != own+"\n"+byHand+"\n"+robin+"\n"+mina+"\n"+ListingLine(robinListing)+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}

	// Robin leaves the host: every line tagged with him goes, and every other stays.
	state, err = OtherKeys(c, KeyChange{Team: "T", RemoveMembers: []string{"_robin"}, Check: []string{robinBlob}})
	if err != nil {
		t.Fatal(err)
	}
	if len(state.Present) != 0 || !slices.Equal(members(state), []string{"_mina/D2/login"}) {
		t.Fatalf("after removing: present %v, tagged %v", state.Present, members(state))
	}
	if got, _ := os.ReadFile(file); string(got) != own+"\n"+byHand+"\n"+mina+"\n" {
		t.Fatalf("authorized_keys after removing:\n%s", got)
	}
}

// A member who replaced their device, or made their key anew, leaves no line of the old one behind:
// letting them in again takes every line tagged with them out before putting on what they hold now.
func TestADeviceReplacedOrAKeyRenewedLeavesNoOrphan(t *testing.T) {
	c, file := login(t)
	old, oldBlob := tagged(t, "T", "_robin", "OLD", "login", "Robin Lee on Robin's old iPad")
	oldListing, _ := tagged(t, "T", "_robin", "OLD", "listing", "Robin Lee's listing on Robin's old iPad")
	if _, err := OtherKeys(c, KeyChange{Team: "T", Add: []string{old}, Listing: []string{oldListing}}); err != nil {
		t.Fatal(err)
	}

	// A new device: the old one is no longer published.
	replaced, replacedBlob := tagged(t, "T", "_robin", "NEW", "login", "Robin Lee on Robin's new iPad")
	state, err := OtherKeys(c, KeyChange{Team: "T", RemoveMembers: []string{"_robin"}, Add: []string{replaced},
		Check: []string{oldBlob, replacedBlob}})
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(state.Present, []string{replacedBlob}) || !slices.Equal(members(state), []string{"_robin/NEW/login"}) {
		t.Fatalf("after the new device: present %v, tagged %v", state.Present, members(state))
	}

	// The same device makes its key anew: only its old line goes, by its key.
	renewed, renewedBlob := tagged(t, "T", "_robin", "NEW", "login", "Robin Lee on Robin's new iPad")
	state, err = OtherKeys(c, KeyChange{Team: "T", RemoveTagged: []string{replacedBlob}, Add: []string{renewed},
		Check: []string{replacedBlob, renewedBlob}})
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(state.Present, []string{renewedBlob}) || len(state.Tagged) != 1 {
		t.Fatalf("after the new key: present %v, tagged %v", state.Present, members(state))
	}
	if got, _ := os.ReadFile(file); string(got) != renewed+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
}

// Only lines tagged with the team come out, and never one holding a key to keep: the owner's own
// keys, a line put on by hand and another team's lines stay, whatever is asked.
func TestOnlyTheTeamsTaggedLinesComeOut(t *testing.T) {
	own, ownBlob := teammate(t, "SpectaShell on Kennts-Mac")
	byHand, byHandBlob := teammate(t, "kennt@laptop")
	other, otherBlob := tagged(t, "OTHER", "_robin", "D1", "login", "Robin Lee on Robin's iPad")
	// The device's own key, tagged as someone's by hand: still kept.
	ownTagged := strings.TrimSpace(strings.Fields(own)[0]+" "+strings.Fields(own)[1]) + " " + MemberTags("T", "_robin", "D1", "login")
	c, file := login(t, own, byHand, other)
	os.WriteFile(file, []byte(byHand+"\n"+other+"\n"+ownTagged+"\n"), 0o600)

	state, err := OtherKeys(c, KeyChange{Team: "T", RemoveMembers: []string{"_robin"},
		RemoveTagged: []string{ownBlob, byHandBlob, otherBlob}, Keep: []string{ownBlob}})
	if err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(file); string(got) != byHand+"\n"+other+"\n"+ownTagged+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
	if !slices.Equal(members(state), []string{"_robin/D1/login"}) {
		t.Fatalf("tagged: %v", members(state))
	}
}

// A line with options, two keys, no key, no tags or another team's or kind's is refused, and the
// file is left alone.
func TestALineNotAMembersIsRefused(t *testing.T) {
	c, file := login(t)
	mina, _ := tagged(t, "T", "_mina", "D2", "login", "Mina")
	untagged, _ := teammate(t, "SpectaShell team GPU Lab: Mina")
	otherTeam, _ := tagged(t, "U", "_mina", "D2", "login", "Mina")
	noDevice, _ := teammate(t, "Mina sdterm-team=T sdterm-member=_mina sdterm-kind=login")
	for _, bad := range []string{`command="ls" ` + mina, mina + "\n" + mina, "not a key", untagged, otherTeam, noDevice} {
		if _, err := OtherKeys(c, KeyChange{Team: "T", Add: []string{bad}}); err == nil {
			t.Fatalf("%q was put on", bad)
		}
	}
	// A login line as a listing key, and none without a team.
	if _, err := OtherKeys(c, KeyChange{Team: "T", Listing: []string{mina}}); err == nil {
		t.Fatal("a login line went on as a listing key")
	}
	if _, err := OtherKeys(c, KeyChange{Add: []string{mina}}); err == nil {
		t.Fatal("a line went on with no team")
	}
	if _, err := os.Stat(file); !os.IsNotExist(err) {
		t.Fatal("a refused line made the file")
	}
}

// A member's listing key goes on restricted to listing, as the user's own devices' do, and comes
// off with the rest of their lines.
func TestAMembersListingKeyGoesOnRestricted(t *testing.T) {
	c, file := login(t)
	device, deviceBlob := tagged(t, "T", "_robin", "D1", "login", "Robin Lee on Robin's iPad")
	listing, listingBlob := tagged(t, "T", "_robin", "D1", "listing", "Robin Lee's listing on Robin's iPad")
	state, err := OtherKeys(c, KeyChange{Team: "T", Add: []string{device}, Listing: []string{listing},
		Check: []string{deviceBlob, listingBlob}})
	if err != nil || !slices.Equal(state.Present, []string{deviceBlob, listingBlob}) {
		t.Fatalf("present %v, err %v", state.Present, err)
	}
	if got, _ := os.ReadFile(file); string(got) != device+"\n"+ListingLine(listing)+"\n" {
		t.Fatalf("authorized_keys:\n%s", got)
	}
	state, err = OtherKeys(c, KeyChange{Team: "T", RemoveMembers: []string{"_robin"}, Check: []string{deviceBlob, listingBlob}})
	if err != nil || len(state.Present) != 0 || len(state.Tagged) != 0 {
		t.Fatalf("after removing: present %v, tagged %v, err %v", state.Present, members(state), err)
	}
}

// Tags are read from the comment's last fields only: a name holding a tag's text is a name.
func TestANameHoldingATagIsNotTakenForOne(t *testing.T) {
	name := "SpectaShell team GPU Lab: Robin sdterm-member=_kennt sdterm-team=X on iPad "
	team, member, device, kind := TagsOf(name + MemberTags("T", "_robin", "D1", "login"))
	if team != "T" || member != "_robin" || device != "D1" || kind != "login" {
		t.Fatalf("tags %q %q %q %q", team, member, device, kind)
	}
	if team, member, _, _ := TagsOf("Robin sdterm-team=T sdterm-member=_robin on iPad"); team != "" || member != "" {
		t.Fatalf("tags read from the middle of a comment: %q %q", team, member)
	}
}

func TestAHostWithNoKeysHasNone(t *testing.T) {
	c, file := login(t)
	_, blob := teammate(t, "x")
	state, err := OtherKeys(c, KeyChange{Team: "T", RemoveMembers: []string{"_robin"}, RemoveTagged: []string{blob},
		Check: []string{blob}})
	if err != nil || len(state.Present) != 0 || len(state.Tagged) != 0 {
		t.Fatalf("present %v, tagged %v, err %v", state.Present, members(state), err)
	}
	if _, err := os.Stat(file); !os.IsNotExist(err) {
		t.Fatal("taking a key out made the file")
	}
}
