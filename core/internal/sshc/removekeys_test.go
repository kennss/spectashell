// removekeys_test.go
// Author: Kennt Kim
// Created: 2026-10-27 · Last updated: 2026-10-27
//
// Purpose: a lost device taken off a host (removekeys.go), against the test SSH server: every line
// holding one of its keys goes — its plain login line, its listing line with options, its line
// tagged in a team — and nothing else does: this device's own key, a key put on by hand, a line
// that is no key; a host where it is not is left as it was.

package sshc

import (
	"os"
	"strings"
	"testing"
)

func TestALostDevicesKeysComeOffEveryLineHoldingThem(t *testing.T) {
	own, ownBlob := teammate(t, "SpectaShell on Kennts-Mac")
	byHand, _ := teammate(t, "kennt@laptop")
	lost, lostBlob := teammate(t, "SpectaShell on iPad")
	lostListing, lostListingBlob := teammate(t, "SpectaShell listing on iPad")
	team, _ := tagged(t, "T", "_kennt", "D9", "login", "Kennt on iPad")
	// The lost iPad's login key also in a team's line, under another comment.
	teamLost := strings.Fields(lost)[0] + " " + strings.Fields(lost)[1] + " " + strings.Fields(team)[2] + " " +
		MemberTags("T", "_kennt", "D9", "login")
	c, file := login(t, own, byHand, lost, ListingLine(lostListing), teamLost, "# a comment, not a key")

	// Its own key is never taken, even when asked.
	n, err := RemoveKeys(c, []string{lostBlob, lostListingBlob, ownBlob}, []string{ownBlob})
	if err != nil {
		t.Fatal(err)
	}
	if n != 3 {
		t.Fatalf("took %d lines out, want 3", n)
	}
	data, _ := os.ReadFile(file)
	left := strings.TrimSpace(string(data))
	if left != strings.Join([]string{own, byHand, "# a comment, not a key"}, "\n") {
		t.Fatalf("authorized_keys is now:\n%s", left)
	}
	// A host where it is not: nothing taken, nothing changed.
	if n, err = RemoveKeys(c, []string{lostBlob}, nil); err != nil || n != 0 {
		t.Fatalf("again: %d, %v", n, err)
	}
}
