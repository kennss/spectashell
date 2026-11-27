// devicekeys.go
// Author: Kennt Kim
// Created: 2026-11-27 · Last updated: 2026-11-27
//
// Purpose: the user's other devices' login keys on a host (Docs/design/06-SYNC.md §1): put in the
// login's ~/.ssh/authorized_keys from a device that logs in there, as the user lets each device in,
// host by host, taken out again, and which of them are there — so an iPhone logs in to a server
// whose password login is off, where it cannot put its own key (CalidaLab's droplet, 2026-11-27).
//
// Notes:
// - A line put on is a plain key and its comment, no options: the device's own authorized_keys
//   line as it publishes it ("SpectaShell on iPhone-13"), the line Add Key writes from the device
//   itself. It goes on through InstallKey, which adds it unless its key is there under any line.
// - A line comes out by its key, whatever its comment (RemoveKeys): the key is what logs in, and a
//   line put on by Add Key, by hand or from here is the same line. Never one holding a key of keep:
//   the device doing it logs in with its own.

package sshc

import "fmt"

// DeviceKeys takes out of the host's authorized_keys every line holding a key of remove (base64
// blobs) and none of keep, puts add (authorized_keys lines) on, and says which keys of check are
// there after. A line to add that is not a plain key is refused before the host is asked anything.
func DeviceKeys(c *Client, add, remove, keep, check []string) ([]string, error) {
	for _, line := range add {
		if err := PlainKeyLine(line); err != nil {
			return nil, fmt.Errorf("adding a key on %s: %v", c.Hop.Label(), err)
		}
	}
	if len(remove) > 0 {
		if _, err := RemoveKeys(c, remove, keep); err != nil {
			return nil, err
		}
	}
	for _, line := range add {
		if err := InstallKey(c, line, nil); err != nil {
			return nil, err
		}
	}
	file, err := readKeys(c)
	if err != nil {
		return nil, err
	}
	there := KeysIn(file)
	var present []string
	for _, b := range check {
		if there[b] {
			present = append(present, b)
		}
	}
	return present, nil
}
