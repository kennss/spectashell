// otherkeys.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-26
//
// Purpose: other people's keys on a host (Docs/DESIGN.md §6.9): a team's members' device keys put
// in the login's ~/.ssh/authorized_keys by someone who logs in there, taken out again, and which of
// them are there — so a teammate logs in with their own key, and leaving a host takes one line.
//
// Notes:
// - A line put on is a plain key and a comment, no options: a teammate's key logs in as the account
//   does, and an option (`command=`, `from=`) is never something the app means to write for them.
//   Each goes on through InstallKey, which adds it unless its key is there under any comment.
// - Taking keys out is InstallKey's own way: every line holding one of the blobs anywhere goes, the
//   file rewritten in place, its mode and owner kept, and left as it was if grep fails. The blobs
//   come on standard input, never in the command line.
// - Which keys are there is read from the file, each line parsed as OpenSSH parses it, options and
//   all; a line that is no key is skipped. A host with no authorized_keys has none.

package sshc

import (
	"bufio"
	"encoding/base64"
	"fmt"
	"strings"

	"golang.org/x/crypto/ssh"
)

const removeKeysScript = `sh -c 'f="$HOME/.ssh/authorized_keys"; old=$(cat); [ -f "$f" ] && [ -n "$old" ] || exit 0; ` +
	`p="$f.sdterm-retired.$$"; t="$f.sdterm-kept.$$"; printf "%s\n" "$old" > "$p"; ` +
	`grep -vF -f "$p" "$f" > "$t"; if [ $? -le 1 ]; then cat "$t" > "$f"; fi; rm -f "$p" "$t"'`

const readKeysScript = `sh -c 'f="$HOME/.ssh/authorized_keys"; [ -f "$f" ] && cat "$f"; exit 0'`

// OtherKeys changes other people's keys on the host and says which of check are there after: add
// are authorized_keys lines with no options, put on unless their key is there; remove are keys
// (base64 blobs) whose lines are taken out first. A line that is not a plain key is refused before
// the host is asked anything.
func OtherKeys(c *Client, add, remove, check []string) (present []string, err error) {
	for _, line := range add {
		if err := PlainKeyLine(line); err != nil {
			return nil, fmt.Errorf("adding a key on %s: %v", c.Hop.Label(), err)
		}
	}
	var blobs []string
	for _, b := range remove {
		if b != "" && !strings.ContainsAny(b, " \t\n") {
			blobs = append(blobs, b)
		}
	}
	if len(blobs) > 0 {
		if err := run(c, removeKeysScript, strings.Join(blobs, "\n")+"\n"); err != nil {
			return nil, fmt.Errorf("taking keys out on %s: %v", c.Hop.Label(), err)
		}
	}
	for _, line := range add {
		if err := InstallKey(c, line, nil); err != nil {
			return nil, err
		}
	}
	if len(check) == 0 {
		return nil, nil
	}
	session, err := c.NewSession()
	if err != nil {
		return nil, err
	}
	defer session.Close()
	out, err := session.Output(readKeysScript)
	if err != nil {
		return nil, fmt.Errorf("reading the keys on %s: %v", c.Hop.Label(), err)
	}
	there := KeysIn(string(out))
	for _, b := range check {
		if there[b] {
			present = append(present, b)
		}
	}
	return present, nil
}

// PlainKeyLine says why line is not an authorized_keys line of a key and a comment alone, or nil.
func PlainKeyLine(line string) error {
	if strings.ContainsAny(line, "\n\r") {
		return fmt.Errorf("a key's line is one line")
	}
	_, _, options, rest, err := ssh.ParseAuthorizedKey([]byte(line))
	if err != nil {
		return err
	}
	if len(options) > 0 {
		return fmt.Errorf("a teammate's key is put on with no options")
	}
	if len(rest) > 0 {
		return fmt.Errorf("one key to a line")
	}
	return nil
}

// KeysIn is the keys (base64 blobs) of an authorized_keys file's lines.
func KeysIn(file string) map[string]bool {
	keys := map[string]bool{}
	scanner := bufio.NewScanner(strings.NewReader(file))
	scanner.Buffer(make([]byte, 64*1024), 1<<20)
	for scanner.Scan() {
		key, _, _, _, err := ssh.ParseAuthorizedKey(scanner.Bytes())
		if err != nil {
			continue
		}
		keys[base64.StdEncoding.EncodeToString(key.Marshal())] = true
	}
	return keys
}

// run runs script on the host with input on its standard input.
func run(c *Client, script, input string) error {
	session, err := c.NewSession()
	if err != nil {
		return err
	}
	defer session.Close()
	session.Stdin = strings.NewReader(input)
	if out, err := session.CombinedOutput(script); err != nil {
		return fmt.Errorf("%v %s", err, strings.TrimSpace(string(out)))
	}
	return nil
}
