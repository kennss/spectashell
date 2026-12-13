// otherkeys.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-12-13
//
// Purpose: HostKeys (Docs/design/07-TEAMS.md §1): a team's members' device keys put on a host by
// someone who logs in there, taken off, and which of them are there, over the host's connection — a
// new one when none is open, asking what a login asks; and RemoveKeys (06-SYNC.md §1): a lost
// device of the user's taken off a host, by its keys; and OwnDevicesOnHost (06-SYNC.md §1): the
// user's other devices' login keys put on a host and taken off, as the user lets each in.
//
// Notes:
// - Only a team's tagged lines are taken off (sshc.OtherKeys), and never one holding this device's
//   own key, whatever the app asks: the connection logs in with it, and taking it off would lock the
//   device out of the host it is managing. A lost device's lines go by its keys (sshc.RemoveKeys),
//   and never one of this device's own login or listing key either.
// - The user's other devices' keys go on a host the user lets them into, never by themselves:
//   nowhere while this device's own keys are revoked, not on a team's host someone else shares
//   (whose owner says who logs in there, 07-TEAMS.md §1) nor before the app has said which hosts
//   those are, and never a revoked key. A device's line comes off by its key; never this device's.

//go:build unix

package bus

import (
	"encoding/base64"
	"fmt"
	"slices"

	"golang.org/x/crypto/ssh"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshc"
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

// onOwnDevicesOnHost puts the user's other devices' login keys on a host and takes them off, as the
// user lets each in there (06-SYNC.md §1), and answers with OwnDevicesOnHostDone.
func (c *Core) onOwnDevicesOnHost(o *cpb.OwnDevicesOnHost) {
	answer := &cpb.OwnDevicesOnHostDone{RequestId: o.GetRequestId()}
	defer func() {
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_OwnDevicesOnHostDone{OwnDevicesOnHostDone: answer}})
	}()
	c.mu.Lock()
	start, revoked := c.start, c.revoked
	c.mu.Unlock()
	if start == nil {
		answer.Error = "the core was not started"
		return
	}
	if len(o.GetAdd()) > 0 && c.ownRevoked(start) {
		answer.Error = "this device was taken off your hosts: it puts no key on them until it has new keys"
		return
	}
	for _, line := range o.GetAdd() {
		key, _, _, _, err := ssh.ParseAuthorizedKey([]byte(line))
		if err != nil {
			answer.Error = fmt.Sprintf("adding a key: %v", err)
			return
		}
		if slices.Contains(revoked, base64.StdEncoding.EncodeToString(key.Marshal())) {
			answer.Error = "a key taken off your hosts goes on none again"
			return
		}
	}
	d := o.GetDestination()
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump()}, c.routeEnv(start))
	if err != nil {
		answer.Error = err.Error()
		return
	}
	if len(o.GetAdd()) > 0 && c.leavesKeys(sshc.RouteKey(hops), start) {
		answer.Error = hops[len(hops)-1].Label() + " is a team's host someone else shares, or the app has not yet " +
			"said which hosts those are: its owner says who logs in there"
		return
	}
	client, release, err := c.clientOn(c.ctx, start, d, 0, true)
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
	present, err := sshc.DeviceKeys(client, o.GetAdd(), o.GetRemove(), keep, o.GetCheck())
	if err != nil {
		answer.Error = err.Error()
	}
	answer.Present = present
}
