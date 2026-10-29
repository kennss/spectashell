// trash.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: the host's Trash for the file manager (Docs/design/03-FILES.md §2, after SiliconDesk's
// sdfile and its trash.go): Move to Trash, the Trash's folder and the records of where its items
// came from, Put Back, Delete Immediately and Empty Trash.
//
// Notes:
// - The freedesktop.org home Trash on Linux, `${XDG_DATA_HOME:-~/.local/share}/Trash`: items in
//   files/, each with info/<name>.trashinfo holding its path, percent-encoded, and the host's local
//   time (no zone: the host's offset now is used to read it). A Mac host's ~/.Trash, where the
//   Finder shows it, keeps no record the host can read, so its items are put back only where the
//   app remembers they were (an undo).
// - Where the Trash is, and the host's offset from UTC, are asked once per connection.
// - Where no command runs (the iPad's own files), the same Trash is kept in Go, in a folder the app
//   names (device.go).
// - Put Back makes the item's folder again when it is gone, as sdfile does, and its record goes
//   with it. Delete Immediately and Empty Trash delete only what is in the Trash's own folder.

package files

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"
)

// trashScript moves the items read from standard input — each a path, then its Trash Info Path
// (percent-encoded) — into the user's Trash, printing where each went: the freedesktop.org home
// Trash, or on a Mac its own ~/.Trash, where the Finder finds it (it keeps no info files there).
const trashScript = device + `
if [ "$(uname -s)" = Darwin ]; then files="$HOME/.Trash"; info=; mkdir -p "$files" || exit 1
else t="${XDG_DATA_HOME:-$HOME/.local/share}/Trash"; files="$t/files"; info="$t/info"
  mkdir -p "$files" "$info" && chmod 700 "$t" || exit 1; fi
d=$(dev "$files") || exit 1
while IFS= read -r p && IFS= read -r enc; do
  if [ ! -e "$p" ] && [ ! -L "$p" ]; then echo "$p is gone" >&2; exit 2; fi
  if [ "$(dev "$p")" != "$d" ]; then echo "$p is on another disk than the Trash, so it cannot go there" >&2; exit 3; fi
  b=${p##*/}; n=$b; i=2
  while [ -e "$files/$n" ] || [ -L "$files/$n" ] || { [ -n "$info" ] && [ -e "$info/$n.trashinfo" ]; }; do
    n="$b $i"; i=$((i+1)); done
  if [ -n "$info" ]; then
    (set -C; printf '[Trash Info]\nPath=%s\nDeletionDate=%s\n' "$enc" "$(date +%Y-%m-%dT%H:%M:%S)" \
      > "$info/$n.trashinfo") || exit 4
  fi
  mv -- "$p" "$files/$n" || { [ -n "$info" ] && rm -f "$info/$n.trashinfo"; exit 5; }
  printf '%s\n' "$files/$n"
done`

// Trash moves paths into the user's Trash: a change for each, those done before a failure
// included.
func (h *Host) Trash(ctx context.Context, paths []string) ([]Change, error) {
	var in strings.Builder
	expanded := make([]string, len(paths))
	for i, p := range paths {
		p = h.Expand(p)
		if strings.ContainsAny(p, "\n\x00") {
			return nil, fmt.Errorf("%q holds a line break, which the Trash cannot record", path.Base(p))
		}
		if p == h.Home || p == "/" {
			return nil, fmt.Errorf("%s cannot go to the Trash", p)
		}
		in.WriteString(p + "\n" + trashPath(p) + "\n")
		expanded[i] = p
	}
	if h.sh == nil {
		return h.trashItemsHere(expanded)
	}
	var out strings.Builder
	err := h.runIO(ctx, strings.NewReader(in.String()), &out, "sh -c "+quote(trashScript))
	went := lines(out.String())
	changes := make([]Change, len(went))
	for i, to := range went {
		changes[i] = Change{From: h.Expand(paths[i]), To: to, Moved: true}
	}
	return changes, err
}

// trashPath is p as a Trash Info file writes it: each element percent-encoded, the slashes kept.
func trashPath(p string) string {
	parts := strings.Split(p, "/")
	for i, part := range parts {
		parts[i] = url.PathEscape(part)
	}
	return strings.Join(parts, "/")
}

// trashDirs is where the host's Trash is: its folder of items, its folder of records (empty on a
// Mac), and the host's offset from UTC in seconds, which the records' times are written in.
type trashDirs struct {
	files, info string
	offset      int
}

// trashPlace asks where the Trash is, once per connection.
func (h *Host) trashPlace() (trashDirs, error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.trash != nil {
		return *h.trash, nil
	}
	if h.sh == nil {
		t, err := h.trashHere()
		if err == nil {
			h.trash = &t
		}
		return t, err
	}
	out, err := h.run(nil, "sh -c "+quote(`if [ "$(uname -s)" = Darwin ]; then printf '%s\n\n' "$HOME/.Trash"
else t="${XDG_DATA_HOME:-$HOME/.local/share}/Trash"; printf '%s\n%s\n' "$t/files" "$t/info"; fi
date +%z`))
	if err != nil {
		return trashDirs{}, fmt.Errorf("finding the Trash: %w", err)
	}
	parts := strings.Split(strings.TrimRight(out, "\n"), "\n")
	if len(parts) != 3 || !path.IsAbs(parts[0]) || parts[1] != "" && !path.IsAbs(parts[1]) {
		return trashDirs{}, fmt.Errorf("the host named its Trash %q", out)
	}
	t := trashDirs{files: path.Clean(parts[0]), offset: zoneOffset(parts[2])}
	if parts[1] != "" {
		t.info = path.Clean(parts[1])
	}
	h.trash = &t
	return t, nil
}

// zoneOffset reads date's %z ("+0900") as seconds east of UTC; 0 when it says nothing readable.
func zoneOffset(z string) int {
	z = strings.TrimSpace(z)
	if len(z) != 5 || z[0] != '+' && z[0] != '-' {
		return 0
	}
	hours, err1 := strconv.Atoi(z[1:3])
	minutes, err2 := strconv.Atoi(z[3:5])
	if err1 != nil || err2 != nil {
		return 0
	}
	seconds := hours*3600 + minutes*60
	if z[0] == '-' {
		return -seconds
	}
	return seconds
}

// TrashFolder is the Trash's folder of items, and whether it records where each came from.
func (h *Host) TrashFolder() (string, bool, error) {
	t, err := h.trashPlace()
	return t.files, t.info != "", err
}

// trashRecord is what a Trash Info says of an item.
type trashRecord struct {
	from string
	at   int64
}

// recordsScript prints, for each Trash Info in the folder named by $1, the item's name, its Path
// and its DeletionDate, each ending in a NUL: one command for the whole Trash, rather than a round
// trip per item.
const recordsScript = `cd "$1" 2>/dev/null || exit 0
for f in *.trashinfo .*.trashinfo; do
  [ -f "$f" ] || continue
  printf '%s\0' "${f%.trashinfo}"
  sed -n 's/^Path=//p' "$f" | head -n 1 | tr -d '\n'; printf '\0'
  sed -n 's/^DeletionDate=//p' "$f" | head -n 1 | tr -d '\n'; printf '\0'
done`

// trashRecords is the Trash's records by item name; none on a Mac, or when they cannot be read
// (the items are listed without them).
func (h *Host) trashRecords(t trashDirs) map[string]trashRecord {
	records := map[string]trashRecord{}
	if t.info == "" {
		return records
	}
	if h.sh == nil {
		return h.trashRecordsHere(t)
	}
	out, err := h.run(nil, "sh -c "+quote(recordsScript)+" sh "+quote(t.info))
	if err != nil {
		return records
	}
	fields := strings.Split(out, "\x00")
	for i := 0; i+2 < len(fields); i += 3 {
		records[fields[i]] = trashRecord{from: unescapeTrashPath(fields[i+1]), at: trashTime(fields[i+2], t.offset)}
	}
	return records
}

// unescapeTrashPath reads a Trash Info's Path; one that cannot be read is left as written.
func unescapeTrashPath(p string) string {
	if decoded, err := url.PathUnescape(p); err == nil {
		p = decoded
	}
	if p != "" && !path.IsAbs(p) {
		p = "/" + p // the home Trash's records are absolute; a relative one is read from the root
	}
	return p
}

// trashTime reads a DeletionDate, written in the host's local time, with the host's offset.
func trashTime(s string, offset int) int64 {
	t, err := time.ParseInLocation("2006-01-02T15:04:05", strings.TrimSpace(s), time.FixedZone("", offset))
	if err != nil {
		return 0
	}
	return t.Unix()
}

// inTrash is p made absolute when it is an item of the Trash's folder, else an error.
func (h *Host) inTrash(t trashDirs, p string) (string, error) {
	p = h.Expand(p)
	if path.Dir(p) != t.files {
		return "", fmt.Errorf("%s is not in the Trash", p)
	}
	return p, nil
}

// PutBack puts items of the Trash back: each to exact's path beside it when given (an undo,
// refused when taken), else where its record says, a name taken there doing what conflict says.
// The item's folder is made when gone and its record removed.
func (h *Host) PutBack(ctx context.Context, trashed, exact []string, conflict Conflict, ask Asker) ([]Change, error) {
	t, err := h.trashPlace()
	if err != nil {
		return nil, err
	}
	if exact != nil && len(exact) != len(trashed) {
		return nil, errors.New("each item needs its own place")
	}
	var records map[string]trashRecord
	if exact == nil {
		records = h.trashRecords(t)
	}
	r := &resolver{conflict: conflict, ask: ask}
	var changes []Change
	for i, p := range trashed {
		if p, err = h.inTrash(t, p); err != nil {
			return changes, err
		}
		var to string
		if exact != nil {
			to = h.Expand(exact[i])
		} else if rec, ok := records[path.Base(p)]; ok && rec.from != "" {
			to = rec.from
		} else {
			return changes, fmt.Errorf("the Trash keeps no record of where %q was", path.Base(p))
		}
		replaced := ""
		if h.exists(to) {
			if exact != nil {
				return changes, fmt.Errorf("%q is taken in %s", path.Base(to), path.Dir(to))
			}
			choice, err := r.decide(ctx, Taken{Incoming: h.entry(p), Existing: h.entry(to), Folder: path.Dir(to),
				Remaining: len(trashed) - i - 1})
			if err != nil {
				return changes, err
			}
			switch choice {
			case ChooseSkip:
				continue
			case ChooseKeepBoth:
				to = h.freeName(path.Dir(to), path.Base(to))
			case ChooseReplace:
				if replaced, err = h.trashFor(ctx, to, p); err != nil {
					return changes, err
				}
			default:
				return changes, ErrStopped
			}
		}
		if err := h.mkdirAll(path.Dir(to)); err != nil {
			return changes, fmt.Errorf("making %s again: %w", path.Dir(to), err)
		}
		if err := h.rename(p, to); err != nil {
			if replaced != "" {
				h.putBackOne(replaced, to)
			}
			return changes, fmt.Errorf("%s: %w", path.Base(p), err)
		}
		h.forget(t, path.Base(p))
		changes = append(changes, Change{From: p, To: to, Moved: true, Replaced: replaced})
	}
	return changes, nil
}

// putBackOne returns an item a Replace put in the Trash to where it was, when the item that was to
// take its place could not.
func (h *Host) putBackOne(trashed, to string) {
	if h.rename(trashed, to) == nil {
		if t, err := h.trashPlace(); err == nil {
			h.forget(t, path.Base(trashed))
		}
	}
}

// forget removes the record of the Trash's item name.
func (h *Host) forget(t trashDirs, name string) {
	if t.info != "" {
		h.remove(path.Join(t.info, name+".trashinfo"))
	}
}

// Delete deletes items of the Trash for good, with their records.
func (h *Host) Delete(ctx context.Context, paths []string) ([]Change, error) {
	t, err := h.trashPlace()
	if err != nil {
		return nil, err
	}
	var changes []Change
	for _, p := range paths {
		if p, err = h.inTrash(t, p); err != nil {
			return changes, err
		}
		if err := h.removeTree(ctx, p); err != nil {
			if ctx.Err() != nil {
				return changes, ctx.Err()
			}
			return changes, fmt.Errorf("%s: %w", path.Base(p), err)
		}
		h.forget(t, path.Base(p))
		changes = append(changes, Change{From: p, Moved: true})
	}
	return changes, nil
}

// emptyScript deletes everything in the folder named by $1, and the records in $2 when named.
const emptyScript = `find "$1" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} + || exit 1
[ -z "$2" ] || find "$2" -mindepth 1 -maxdepth 1 -name '*.trashinfo' -exec rm -f -- {} +`

// EmptyTrash deletes everything in the Trash for good.
func (h *Host) EmptyTrash(ctx context.Context) error {
	t, err := h.trashPlace()
	if err != nil {
		return err
	}
	if !h.exists(t.files) {
		return nil
	}
	if h.sh == nil {
		return h.emptyHere(ctx, t)
	}
	return h.runUntilStopped(ctx, "sh", "-c", emptyScript, "sh", t.files, t.info)
}
