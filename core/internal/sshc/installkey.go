// installkey.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-24
//
// Purpose: putting this device's key on a host (Docs/DESIGN.md §5.2): after a login with a
// password, with the user's yes, the key's line is added to ~/.ssh/authorized_keys there, so the
// next login needs no password; the keys this device had before are taken out.
//
// Notes:
// - The script is SiliconDesk's SessionInstaller.installKey's (2026-10-22), with its temporary
//   files named for sdterm: the line is added unless its key is already there, after a newline if
//   the file lacks a final one; a line holding a retired key's blob anywhere is taken out, the file
//   rewritten in place (its mode and owner kept), and left as it was if grep fails. It runs in
//   `sh`, whatever the user's shell; the key and the blobs come on standard input, never in the
//   command line.
// - "Already there" is the key's blob in any field of a line, not the whole line: the comment
//   changed from "sdTerm on …" to "SpectaShell on …" (Kennt, 2026-10-24), and a host holding the
//   key under the old comment would otherwise get it twice. Any field, so a line starting with
//   options (from="…") is found too.

package sshc

import (
	"fmt"
	"strings"
)

const installKeyScript = `sh -c 'umask 077; mkdir -p "$HOME/.ssh"; f="$HOME/.ssh/authorized_keys"; touch "$f"; ` +
	`IFS= read -r k; old=$(cat); ` +
	`if [ -n "$old" ]; then p="$f.sdterm-retired.$$"; t="$f.sdterm-kept.$$"; printf "%s\n" "$old" > "$p"; ` +
	`grep -vF -f "$p" "$f" > "$t"; if [ $? -le 1 ]; then cat "$t" > "$f"; fi; rm -f "$p" "$t"; fi; ` +
	`b=$(printf "%s\n" "$k" | awk "{print \$2}"); ` +
	`awk -v b="$b" "{for (i = 1; i <= NF; i++) if (\$i == b) f = 1} END {exit !f}" "$f" && exit 0; if [ -s "$f" ] && [ -n "$(tail -c 1 "$f")" ]; then echo >> "$f"; fi; ` +
	`printf "%s\n" "$k" >> "$f"'`

// InstallKey adds line (an authorized_keys line) to the host's authorized_keys and takes out the
// lines holding any of retired (base64 key blobs).
func InstallKey(c *Client, line string, retired []string) error {
	session, err := c.NewSession()
	if err != nil {
		return err
	}
	defer session.Close()
	input := []string{line}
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
