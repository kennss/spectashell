// otherkeys.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-26
//
// Purpose: HostKeys (Docs/DESIGN.md §6.9): a team's members' device keys put on a host by someone
// who logs in there, taken off, and which of them are there, over the host's connection — a new one
// when none is open, asking what a login asks.
//
// Notes:
// - This device's own key is never taken off, whatever the app asks: the connection logs in with it,
//   and taking it off would lock the device out of the host it is managing.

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
	var own string
	if device := deviceKey(start); device != nil {
		own = base64.StdEncoding.EncodeToString(device.Marshal())
	}
	var remove []string
	for _, b := range k.GetRemove() {
		if b != own {
			remove = append(remove, b)
		}
	}
	answer.Present, err = sshc.OtherKeys(client, k.GetAdd(), remove, k.GetCheck())
	if err != nil {
		answer.Error = err.Error()
	}
}
