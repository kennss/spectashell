// otherkeys.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-30
//
// Purpose: HostKeys (Docs/design/07-TEAMS.md §1): a team's members' device keys put on a host by
// someone who logs in there, taken off, and which of them are there, over the host's connection — a
// new one when none is open, asking what a login asks; and RemoveKeys (06-SYNC.md §1): a lost
// device of the user's taken off a host, by its keys.
//
// Notes:
// - Only a team's tagged lines are taken off (sshc.OtherKeys), and never one holding this device's
//   own key, whatever the app asks: the connection logs in with it, and taking it off would lock the
//   device out of the host it is managing. A lost device's lines go by its keys (sshc.RemoveKeys),
//   and never one of this device's own login or listing key either.

//go:build unix

package bus

import (
	"encoding/base64"

	"golang.org/x/crypto/ssh"

	cpb "github.com/kennss/sdTerm/core/gen/sdterm/core/v1"
	"github.com/kennss/sdTerm/core/internal/sshc"
)

// onHostKeys changes and reads teammates' keys on a host, and answers with HostKeysDone.
func (c *Core) onHostKeys(k *cpb.HostKeys) {
	answer := &cpb.HostKeysDone{RequestId: k.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_HostKeysDone{HostKeysDone: answer}}) }()
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		answer.Error = "the core was not started"
		return
	}
	client, release, err := c.clientOn(c.ctx, start, k.GetDestination(), 0, true)
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	var keep []string
	if device := deviceKey(start); device != nil {
		keep = append(keep, base64.StdEncoding.EncodeToString(device.Marshal()))
	}
	state, err := sshc.OtherKeys(client, sshc.KeyChange{Team: k.GetTeam(), Add: k.GetAdd(), Listing: k.GetAddListing(),
		RemoveMembers: k.GetRemoveMembers(), RemoveTagged: k.GetRemoveTagged(), Keep: keep, Check: k.GetCheck()})
	if err != nil {
		answer.Error = err.Error()
	}
	answer.Present = state.Present
	for _, t := range state.Tagged {
		answer.Tagged = append(answer.Tagged, &cpb.TaggedKey{Member: t.Member, Device: t.Device, Kind: t.Kind, Blob: t.Blob})
	}
}

// onRemoveKeys takes a lost device's keys off a host, and answers with KeysRemoved.
func (c *Core) onRemoveKeys(r *cpb.RemoveKeys) {
	answer := &cpb.KeysRemoved{RequestId: r.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_KeysRemoved{KeysRemoved: answer}}) }()
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		answer.Error = "the core was not started"
		return
	}
	client, release, err := c.clientOn(c.ctx, start, r.GetDestination(), 0, true)
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	var keep []string
	for _, key := range []ssh.PublicKey{deviceKey(start), listingKey(start)} {
		if key != nil {
			keep = append(keep, base64.StdEncoding.EncodeToString(key.Marshal()))
		}
	}
	n, err := sshc.RemoveKeys(client, r.GetBlobs(), keep)
	if err != nil {
		answer.Error = err.Error()
	}
	answer.Removed = uint32(n)
}
