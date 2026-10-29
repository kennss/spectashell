// otherkeys.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-30
//
// Purpose: a team's members' keys on a host (Docs/design/07-TEAMS.md §1): their device keys and
// listing keys put in the login's ~/.ssh/authorized_keys by its owner, who logs in there, taken out
// again, and which of them are there — so a teammate logs in with their own key, and leaving a host
// takes their lines.
//
// Notes:
// - Every line put on is tagged at the end of its comment with its team, member, device and kind
//   (MemberTags; Kennt's review, 2026-10-26), and a line not tagged so is refused. What is taken
//   out is only a line tagged with the team, by its member or its key, and never one holding a key
//   of Keep (the device's own): the owner's own keys, and any line put on by hand, cannot be taken
//   out from here. A member is let out by every line tagged with them as the host holds it, not by
//   the keys their record holds now: a device replaced, or a key made anew, would otherwise leave
//   its old line behind for good. What is there is read back the same way, so whoever lets members
//   in sees the host, not a record.
// - Tags are read only from the comment's last fields (TagsOf): a member names their own device,
//   and a name holding "sdterm-member=…" must not make a line someone else's.
// - A login line is a plain key and a comment, no options: a teammate's key logs in as the account
//   does, and an option (`command=`, `from=`) is never something the app means to write for them. A
//   listing key comes plain too and goes on as ListingLine makes it, restricted to listing the
//   keepers (02-CONNECTIONS.md §3), so a teammate's device lists the host's kept shells with no
//   login of its own. Each goes on through InstallKey, which adds it unless its key is there under
//   any line.
// - Lines are taken out whole (grep -x), the file rewritten in place, its mode and owner kept, and
//   left as it was if grep fails. The lines come on standard input, never in the command line.
// - Which keys are there is read from the file, each line parsed as OpenSSH parses it, options and
//   all; a line that is no key is skipped. A host with no authorized_keys has none.

package sshc

import (
	"bufio"
	"encoding/base64"
	"fmt"
	"slices"
	"strings"

	"golang.org/x/crypto/ssh"
)

const removeLinesScript = `sh -c 'f="$HOME/.ssh/authorized_keys"; old=$(cat); [ -f "$f" ] && [ -n "$old" ] || exit 0; ` +
	`p="$f.sdterm-retired.$$"; t="$f.sdterm-kept.$$"; printf "%s\n" "$old" > "$p"; ` +
	`grep -vxF -f "$p" "$f" > "$t"; if [ $? -le 1 ]; then cat "$t" > "$f"; fi; rm -f "$p" "$t"'`

const readKeysScript = `sh -c 'f="$HOME/.ssh/authorized_keys"; [ -f "$f" ] && cat "$f"; exit 0'`

// KeyChange is what to change of a team's members' lines on a host, and what to read back.
type KeyChange struct {
	// Team names the team (its group's id). Every line added is tagged with it, and only lines
	// tagged with it are taken out or read back (KeyState.Tagged).
	Team string
	// Add are a member's login lines, a key and a tagged comment with no options (MemberTags, kind
	// "login"), put on unless their key is there under any line.
	Add []string
	// Listing are the same for a member's listing keys (kind "listing"), put on restricted
	// (ListingLine).
	Listing []string
	// RemoveMembers are members whose tagged lines are all taken out, first, whatever key each holds:
	// a device replaced or a key made anew leaves none behind.
	RemoveMembers []string
	// RemoveTagged are keys (base64 blobs) whose tagged lines are taken out, first.
	RemoveTagged []string
	// Keep are keys (blobs) never taken out, whatever line holds them: the device's own.
	Keep []string
	// Check are keys (blobs) to say whether they are there, under any line, after.
	Check []string
}

// TaggedKey is a line of authorized_keys tagged as a team member's (MemberTags).
type TaggedKey struct {
	Member, Device, Kind string
	// Comment is the line's comment before its tags.
	Comment string
	// Blob is its key's base64 blob.
	Blob string
	// Line is the line as the file holds it, which is what is taken out.
	Line string
}

// KeyState is what OtherKeys read back.
type KeyState struct {
	// Present are the keys of KeyChange.Check that are there.
	Present []string
	// Tagged are the lines tagged with KeyChange.Team, in the file's order.
	Tagged []TaggedKey
}

// The tags at the end of a member's line's comment (MemberTags).
const (
	tagTeam   = "sdterm-team="
	tagMember = "sdterm-member="
	tagDevice = "sdterm-device="
	tagKind   = "sdterm-kind="
)

// MemberTags is the end of a member's line's comment: "sdterm-team=<team> sdterm-member=<member>
// sdterm-device=<device> sdterm-kind=<kind>". Only the comment's last fields are read as tags
// (TagsOf), so a name before them that holds a tag's text is not taken for one.
func MemberTags(team, member, device, kind string) string {
	return tagTeam + team + " " + tagMember + member + " " + tagDevice + device + " " + tagKind + kind
}

// TagsOf reads the tags at the end of comment: the run of its last fields that start "sdterm-".
// A later field of a run wins over an earlier one of the same tag.
func TagsOf(comment string) (team, member, device, kind string) {
	_, tags := splitTags(comment)
	for _, f := range tags {
		switch {
		case strings.HasPrefix(f, tagTeam):
			team = strings.TrimPrefix(f, tagTeam)
		case strings.HasPrefix(f, tagMember):
			member = strings.TrimPrefix(f, tagMember)
		case strings.HasPrefix(f, tagDevice):
			device = strings.TrimPrefix(f, tagDevice)
		case strings.HasPrefix(f, tagKind):
			kind = strings.TrimPrefix(f, tagKind)
		}
	}
	return
}

// splitTags is comment's text and its tags, the run of its last fields that start "sdterm-".
func splitTags(comment string) (text string, tags []string) {
	fields := strings.Fields(comment)
	i := len(fields)
	for i > 0 && strings.HasPrefix(fields[i-1], "sdterm-") {
		i--
	}
	return strings.Join(fields[:i], " "), fields[i:]
}

// OtherKeys changes a team's members' lines on the host as ch says, and reads back what it asks.
// A line to add that is not a plain key, or not tagged as a member's of ch.Team, is refused before
// the host is asked anything.
func OtherKeys(c *Client, ch KeyChange) (KeyState, error) {
	if ch.Team == "" || strings.ContainsAny(ch.Team, " \t\n") {
		return KeyState{}, fmt.Errorf("a member's key on %s needs its team", c.Hop.Label())
	}
	for _, line := range ch.Add {
		if err := memberLine(line, ch.Team, "login"); err != nil {
			return KeyState{}, fmt.Errorf("adding a key on %s: %v", c.Hop.Label(), err)
		}
	}
	for _, line := range ch.Listing {
		if err := memberLine(line, ch.Team, "listing"); err != nil {
			return KeyState{}, fmt.Errorf("adding a key on %s: %v", c.Hop.Label(), err)
		}
	}
	if len(ch.RemoveMembers) > 0 || len(ch.RemoveTagged) > 0 {
		file, err := readKeys(c)
		if err != nil {
			return KeyState{}, err
		}
		var lines []string
		for _, t := range TaggedIn(file, ch.Team) {
			if slices.Contains(ch.Keep, t.Blob) {
				continue
			}
			if (t.Member != "" && slices.Contains(ch.RemoveMembers, t.Member)) || slices.Contains(ch.RemoveTagged, t.Blob) {
				lines = append(lines, t.Line)
			}
		}
		if len(lines) > 0 {
			if err := run(c, removeLinesScript, strings.Join(lines, "\n")+"\n"); err != nil {
				return KeyState{}, fmt.Errorf("taking keys out on %s: %v", c.Hop.Label(), err)
			}
		}
	}
	for _, line := range ch.Add {
		if err := InstallKey(c, line, nil); err != nil {
			return KeyState{}, err
		}
	}
	for _, line := range ch.Listing {
		if err := InstallKey(c, ListingLine(line), nil); err != nil {
			return KeyState{}, err
		}
	}
	file, err := readKeys(c)
	if err != nil {
		return KeyState{}, err
	}
	var state KeyState
	there := KeysIn(file)
	for _, b := range ch.Check {
		if there[b] {
			state.Present = append(state.Present, b)
		}
	}
	state.Tagged = TaggedIn(file, ch.Team)
	return state, nil
}

// memberLine says why line is not a plain key line tagged as a member's of team, of kind, or nil.
func memberLine(line, team, kind string) error {
	if err := PlainKeyLine(line); err != nil {
		return err
	}
	_, comment, _, _, _ := ssh.ParseAuthorizedKey([]byte(line))
	lineTeam, member, device, lineKind := TagsOf(comment)
	if lineTeam != team || member == "" || device == "" || lineKind != kind {
		return fmt.Errorf("a member's line is tagged with its team, member, device and kind")
	}
	return nil
}

// readKeys is the host's authorized_keys; empty when there is none.
func readKeys(c *Client) (string, error) {
	session, err := c.NewSession()
	if err != nil {
		return "", err
	}
	defer session.Close()
	out, err := session.Output(readKeysScript)
	if err != nil {
		return "", fmt.Errorf("reading the keys on %s: %v", c.Hop.Label(), err)
	}
	return string(out), nil
}

// TaggedIn is the lines of an authorized_keys file tagged with team.
func TaggedIn(file, team string) []TaggedKey {
	var out []TaggedKey
	scanner := bufio.NewScanner(strings.NewReader(file))
	scanner.Buffer(make([]byte, 64*1024), 1<<20)
	for scanner.Scan() {
		key, comment, _, _, err := ssh.ParseAuthorizedKey(scanner.Bytes())
		if err != nil {
			continue
		}
		lineTeam, member, device, kind := TagsOf(comment)
		if lineTeam != team {
			continue
		}
		text, _ := splitTags(comment)
		out = append(out, TaggedKey{Member: member, Device: device, Kind: kind, Comment: text,
			Blob: base64.StdEncoding.EncodeToString(key.Marshal()), Line: scanner.Text()})
	}
	return out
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
