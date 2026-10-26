// otherkeys.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-26
//
// Purpose: HostKeys (Docs/DESIGN.md §6.9): a team's members' device keys put on a host by someone
// who logs in there, taken off, and which of them are there, over the host's connection — a new one
// when none is open, asking what a login asks.
//
// Notes:
// - Only a team's tagged lines are taken off (sshc.OtherKeys), and never one holding this device's
//   own key, whatever the app asks: the connection logs in with it, and taking it off would lock the
//   device out of the host it is managing.

//go:build unix

package bus

import (
	"encoding/base64"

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
