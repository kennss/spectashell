// removekeys.go
// Author: Kennt Kim
// Created: 2026-10-27 · Last updated: 2026-10-30
//
// Purpose: a lost device taken off a host (Docs/design/06-SYNC.md §1): every line of the login's
// ~/.ssh/authorized_keys that holds one of the device's keys — its login key and its listing key —
// taken out, whatever its comment, tags or options, so whoever holds the device logs in there no
// more.
//
// Notes:
// - A line is matched by its key, parsed as OpenSSH parses the line, options and all: the device's
//   name in a comment is no one's (every iPad is "iPad"), and the key is what logs in. A line that
//   is no key is never touched.
// - A key of keep is never taken out, whatever the app asks: the device doing the taking logs in with
//   its own, and taking it off would lock it out of the host.
// - Lines go out as OtherKeys takes them (removeLinesScript): whole, the file rewritten in place,
//   its mode and owner kept, left as it was if grep fails, the lines on standard input. The file is
//   read again after, and a key still there is an error: the user must not be told a lost device is
//   off a host it can still log in to.

package sshc

import (
	"bufio"
	"encoding/base64"
	"fmt"
	"slices"
	"strings"

	"golang.org/x/crypto/ssh"
)

// RemoveKeys takes out of the host's authorized_keys every line holding a key of blobs (base64 of
// the key's wire form) and none of keep, and says how many lines it took out.
func RemoveKeys(c *Client, blobs, keep []string) (int, error) {
	file, err := readKeys(c)
	if err != nil {
		return 0, err
	}
	lines := linesHolding(file, blobs, keep)
	if len(lines) == 0 {
		return 0, nil
	}
	if err := run(c, removeLinesScript, strings.Join(lines, "\n")+"\n"); err != nil {
		return 0, fmt.Errorf("taking keys out on %s: %v", c.Hop.Label(), err)
	}
	if file, err = readKeys(c); err != nil {
		return 0, err
	}
	if left := linesHolding(file, blobs, keep); len(left) > 0 {
		return 0, fmt.Errorf("%d line(s) holding the key are still on %s", len(left), c.Hop.Label())
	}
	return len(lines), nil
}

// linesHolding is the lines of an authorized_keys file whose key is one of blobs and none of keep.
func linesHolding(file string, blobs, keep []string) []string {
	var out []string
	scanner := bufio.NewScanner(strings.NewReader(file))
	scanner.Buffer(make([]byte, 64*1024), 1<<20)
	for scanner.Scan() {
		key, _, _, _, err := ssh.ParseAuthorizedKey(scanner.Bytes())
		if err != nil {
			continue
		}
		blob := base64.StdEncoding.EncodeToString(key.Marshal())
		if slices.Contains(blobs, blob) && !slices.Contains(keep, blob) {
			out = append(out, scanner.Text())
		}
	}
	return out
}
