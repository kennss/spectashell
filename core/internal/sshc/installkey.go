// installkey.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-30
//
// Purpose: putting this device's key on a host (Docs/design/02-CONNECTIONS.md §2): after a login
// with a password, with the user's yes, the key's line is added to ~/.ssh/authorized_keys there, so
// the next login needs no password; the keys this device had before are taken out.
//
// Notes:
// - The script is SiliconDesk's SessionInstaller.installKey's (2026-10-22), with its temporary
//   files named for sdterm: the line is added unless its key is already there, after a newline if
//   the file lacks a final one; a line holding a retired key's blob anywhere is taken out, the file
//   rewritten in place (its mode and owner kept), and left as it was if grep fails. It runs in
//   `sh`, whatever the user's shell; the key's blob, its line and the retired blobs come on
//   standard input, in that order, never in the command line.
// - "Already there" is the key's blob in any field of a line, not the whole line: the comment
//   changed from "sdTerm on …" to "SpectaShell on …" (Kennt, 2026-10-24), and a host holding the
//   key under the old comment would otherwise get it twice. Any field, so a line starting with
//   options (from="…") is found too.
// - The blob is the one Go parses from the line, not the line's second field as SiliconDesk's
//   script takes it: a listing key's line starts with options (`restrict,command="… list"`), so
//   its second field is `list"` in every one, and the second device's listing key was taken for
//   the first's and never put on (2026-10-25). SiliconDesk installs only lines with no options.

package sshc

import (
	"encoding/base64"
	"fmt"
	"strings"

	"golang.org/x/crypto/ssh"
)

const installKeyScript = `sh -c 'umask 077; mkdir -p "$HOME/.ssh"; f="$HOME/.ssh/authorized_keys"; touch "$f"; ` +
	`IFS= read -r b; IFS= read -r k; old=$(cat); ` +
	`if [ -n "$old" ]; then p="$f.sdterm-retired.$$"; t="$f.sdterm-kept.$$"; printf "%s\n" "$old" > "$p"; ` +
	`grep -vF -f "$p" "$f" > "$t"; if [ $? -le 1 ]; then cat "$t" > "$f"; fi; rm -f "$p" "$t"; fi; ` +
	`awk -v b="$b" "{for (i = 1; i <= NF; i++) if (\$i == b) f = 1} END {exit !f}" "$f" && exit 0; if [ -s "$f" ] && [ -n "$(tail -c 1 "$f")" ]; then echo >> "$f"; fi; ` +
	`printf "%s\n" "$k" >> "$f"'`

// InstallKey adds line (an authorized_keys line) to the host's authorized_keys and takes out the
// lines holding any of retired (base64 key blobs). A line holding no key is refused before the host
// is asked anything.
func InstallKey(c *Client, line string, retired []string) error {
	key, _, _, _, err := ssh.ParseAuthorizedKey([]byte(line))
	if err != nil {
		return fmt.Errorf("adding a key on %s: %v", c.Hop.Label(), err)
	}
	session, err := c.NewSession()
	if err != nil {
		return err
	}
	defer session.Close()
	input := []string{base64.StdEncoding.EncodeToString(key.Marshal()), line}
	for _, b := range retired {
		if b != "" && !strings.ContainsAny(b, " \t\n") {
			input = append(input, b)
		}
	}
	session.Stdin = strings.NewReader(strings.Join(input, "\n") + "\n")
	if out, err := session.CombinedOutput(installKeyScript); err != nil {
		return fmt.Errorf("adding this device's key on %s: %v %s", c.Hop.Label(), err, strings.TrimSpace(string(out)))
	}
	return nil
}
