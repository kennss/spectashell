// manage.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: the file manager's work on a host's files (Docs/design/03-FILES.md §2, after
// SiliconDesk's sdfile): a folder listed (the Trash's with where each item came from), a new
// folder, a rename, Move to Trash, Put Back, Delete Immediately and Empty Trash, permissions set,
// and copies, moves and the Finder's drops between folders, with the user's answer to a name taken
// — done on the host, so a large copy never travels through the device. Each change says what each
// item became (Change), which is what the app's undo reverses.
//
// Notes:
// - Listing needs SFTP (one round trip for a folder, its entries' sizes, times and modes); a host
//   without it is told so. The changes run as SFTP calls where one is enough (a new folder, a
//   rename, a move within one disk) and as commands on the host otherwise.
// - The Trash is the freedesktop.org home Trash, as sdfile's: an item is renamed into
//   `${XDG_DATA_HOME:-~/.local/share}/Trash/files` beside its `info/<name>.trashinfo` (its path,
//   percent-encoded, and the host's local time). A Mac host's is its own ~/.Trash, where the Finder
//   shows it; it keeps no record the host can read (the Finder's is in .DS_Store), so Put Back
//   there needs the path the app remembers. Only a rename, never a copy: an item on another disk
//   than the Trash is refused, as sdfile refuses it. Delete Immediately deletes only what is in the
//   Trash.
// - A name taken in the target folder does what the change says (Conflict): the new item
//   numbered "name 2" (the Finder's Keep Both), the old one put in the Trash first (Replace, so it
//   can be undone, and put back when the copy then fails), the item skipped, or the user asked
//   (Asker), whose answer may hold for the rest. A copy into its own folder never asks: it is a
//   duplicate. A folder never goes into itself, nor replaces one holding it. A link is copied or
//   moved as a link (cp -a), never followed.
// - A move within one disk is a rename; across disks it is a copy, then the original removed —
//   two steps, so stopping it during the copy removes the part copied and leaves the original
//   whole, never half of each. A drop (Place) follows the Finder: a move within one disk, a copy,
//   the original kept, from another.
// - A command that may run long (cp, rm) stops when its channel closes: it runs beside a reader of
//   the channel's input that ends it at end of input, because a host's sshd may not pass signals
//   on (before OpenSSH 8.1), and closing the channel alone leaves cp running.

package files

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strconv"
	"strings"
)

// Entry is one item of a folder.
type Entry struct {
	Name string
	// Folder: a folder, or a link to one. Link: a symbolic link, naming LinkTarget; Broken when
	// that is gone.
	Folder, Link, Broken bool
	LinkTarget           string
	// Size in bytes and Modified in Unix seconds: a link's are its target's.
	Size, Modified int64
	// Mode is the permission bits as chmod takes them (0755, with 04000, 02000, 01000).
	Mode uint32
	// Dir is the folder holding it, set where an answer is not one folder's (a search, Get Info,
	// a name taken).
	Dir string
	// In the Trash: where it was (empty when no record says) and when it was put there (Unix
	// seconds; 0 when not known).
	TrashedFrom string
	TrashedAt   int64
}

// Listing is a folder read: its path made absolute, its last change, its entries — none, and
// Unchanged, when it was not changed since the time asked about — and whether it is the Trash's.
type Listing struct {
	Dir       string
	Modified  int64
	Entries   []Entry
	Unchanged bool
	Trash     bool
}

// Change is what one item of a change became: where it was and is (From empty for a new folder or
// an archive made, To empty when deleted for good), whether it left where it was (false for a
// copy, whose original stays), and where an item it replaced went in the Trash.
type Change struct {
	From, To string
	Moved    bool
	Replaced string
}

// How says how items go into a folder.
type How int

const (
	Copying How = iota
	Moving
	// Placing is the Finder's drop: a move within one disk, a copy from another.
	Placing
)

// Conflict is what a name taken in the target folder does.
type Conflict int

const (
	KeepBoth Conflict = iota
	Ask
	Replace
	Skip
)

// Choice is the user's answer to a name taken.
type Choice int

const (
	ChooseStop Choice = iota
	ChooseReplace
	ChooseKeepBoth
	ChooseSkip
)

// Taken is a name taken that a change asks about: the item placed, the one there, the folder, and
// how many items are still to place after this one.
type Taken struct {
	Incoming, Existing Entry
	Folder             string
	Remaining          int
}

// Asker asks the user about a name taken and waits for the answer; forAll makes it the answer to
// every name taken after it in the change.
type Asker func(ctx context.Context, t Taken) (choice Choice, forAll bool, err error)

// ErrStopped is a change the user stopped at a name taken.
var ErrStopped = errors.New("stopped at a name taken")

// ErrNoSFTP is a host that serves no SFTP, which listing a folder needs.
var ErrNoSFTP = errors.New("this host serves no SFTP, which the file manager needs")

// Expand makes p absolute and clean: empty or "~" is the home, "~/x" under it.
func (h *Host) Expand(p string) string {
	switch {
	case p == "" || p == "~":
		return h.Home
	case strings.HasPrefix(p, "~/"):
		return path.Join(h.Home, p[2:])
	case !path.IsAbs(p):
		return path.Join(h.Home, p)
	}
	return path.Clean(p)
}

// List reads folder dir; nothing but its time, and Unchanged, when it changed last at
// unlessModified (non-zero). The Trash's folder lists where each item came from.
func (h *Host) List(dir string, unlessModified int64) (Listing, error) {
	if h.fs == nil {
		return Listing{}, ErrNoSFTP
	}
	out := Listing{Dir: h.Expand(dir)}
	st, err := h.fs.Stat(out.Dir)
	if err != nil {
		return out, describe(err, out.Dir)
	}
	if !st.IsDir() {
		return out, fmt.Errorf("%s is not a folder", out.Dir)
	}
	out.Modified = st.ModTime().Unix()
	if unlessModified != 0 && out.Modified == unlessModified {
		out.Unchanged = true
		return out, nil
	}
	infos, err := h.fs.ReadDir(out.Dir)
	if err != nil {
		return out, describe(err, out.Dir)
	}
	out.Entries = make([]Entry, 0, len(infos))
	for _, info := range infos {
		out.Entries = append(out.Entries, h.entryOf(out.Dir, info))
	}
	if t, err := h.trashPlace(); err == nil && out.Dir == t.files {
		out.Trash = true
		records := h.trashRecords(t)
		for i := range out.Entries {
			if r, ok := records[out.Entries[i].Name]; ok {
				out.Entries[i].TrashedFrom, out.Entries[i].TrashedAt = r.from, r.at
			}
		}
	}
	return out, nil
}

// entryOf is the entry for info, an item of folder dir: a link's kind, size and time are its
// target's.
func (h *Host) entryOf(dir string, info os.FileInfo) Entry {
	e := Entry{Name: info.Name(), Folder: info.IsDir(), Size: info.Size(), Modified: info.ModTime().Unix(),
		Mode: permissions(info.Mode())}
	if info.Mode()&os.ModeSymlink != 0 {
		e.Link = true
		p := path.Join(dir, info.Name())
		e.LinkTarget, _ = h.fs.ReadLink(p)
		if target, err := h.fs.Stat(p); err == nil {
			e.Folder, e.Size, e.Modified = target.IsDir(), target.Size(), target.ModTime().Unix()
		} else {
			e.Broken = true
		}
	}
	return e
}

// entry is p's entry with its folder; only its name without SFTP, or when it cannot be read.
func (h *Host) entry(p string) Entry {
	e := Entry{Name: path.Base(p)}
	if h.fs != nil {
		if info, err := h.fs.Lstat(p); err == nil {
			e = h.entryOf(path.Dir(p), info)
		}
	}
	e.Dir = path.Dir(p)
	return e
}

// permissions is mode's bits as chmod writes them.
func permissions(mode os.FileMode) uint32 {
	bits := uint32(mode.Perm())
	if mode&os.ModeSetuid != 0 {
		bits |= 0o4000
	}
	if mode&os.ModeSetgid != 0 {
		bits |= 0o2000
	}
	if mode&os.ModeSticky != 0 {
		bits |= 0o1000
	}
	return bits
}

// describe says what an SFTP error means for p in words.
func describe(err error, p string) error {
	switch {
	case errors.Is(err, os.ErrNotExist):
		return fmt.Errorf("%s is gone", p)
	case errors.Is(err, os.ErrPermission):
		return fmt.Errorf("%s may not be read", p)
	}
	return err
}

// NewFolder makes a folder named name in dir and returns its path; a name taken is an error.
func (h *Host) NewFolder(dir, name string) (string, error) {
	p := path.Join(h.Expand(dir), cleanName(name))
	if h.exists(p) {
		return "", fmt.Errorf("%q is taken in this folder", path.Base(p))
	}
	if h.fs != nil {
		return p, h.fs.Mkdir(p)
	}
	_, err := h.run(nil, "mkdir -- "+quote(p))
	return p, err
}

// Rename renames p to name in its folder and returns its new path; a name taken is an error.
func (h *Host) Rename(p, name string) (string, error) {
	p = h.Expand(p)
	to := path.Join(path.Dir(p), cleanName(name))
	if to == p {
		return p, nil
	}
	if h.exists(to) {
		return "", fmt.Errorf("%q is taken in this folder", path.Base(to))
	}
	return to, h.rename(p, to)
}

// SetMode sets p's permission bits (0755, with the set-id and sticky bits).
func (h *Host) SetMode(p string, mode uint32) (Change, error) {
	p = h.Expand(p)
	if mode > 0o7777 {
		return Change{}, fmt.Errorf("%o is not a permission", mode)
	}
	var err error
	if h.fs != nil {
		err = h.fs.Chmod(p, fileMode(mode))
	} else {
		// "--" goes before the mode: a Mac's chmod reads one after it as a file.
		_, err = h.run(nil, fmt.Sprintf("chmod -- %o %s", mode, quote(p)))
	}
	if err != nil {
		return Change{}, describe(err, p)
	}
	return Change{From: p, To: p}, nil
}

// fileMode is chmod's bits as Go's mode, which SFTP sends as the host's.
func fileMode(bits uint32) os.FileMode {
	mode := os.FileMode(bits & 0o777)
	if bits&0o4000 != 0 {
		mode |= os.ModeSetuid
	}
	if bits&0o2000 != 0 {
		mode |= os.ModeSetgid
	}
	if bits&0o1000 != 0 {
		mode |= os.ModeSticky
	}
	return mode
}

// device prints the disk its argument is on: GNU stat's -c on Linux, BSD stat's -f on a Mac.
const device = `dev() { stat -c %d -- "$1" 2>/dev/null || stat -f %d -- "$1"; }`

func lines(s string) []string {
	var out []string
	for _, line := range strings.Split(strings.TrimRight(s, "\n"), "\n") {
		if line != "" {
			out = append(out, line)
		}
	}
	return out
}

// untilClosed runs its arguments as a command that ends when the channel's input does: when the
// device stops the work, closing the channel stops the command (see the file's notes).
// The watcher reads with the shell's own read, not a cat: killed when the command ends, a subshell
// takes a cat child with it only by luck, and a cat left over held the channel's output open, so
// the command's end never reached the device.
const untilClosed = `exec 3<&0
"$@" </dev/null & c=$!
(while IFS= read -r _ <&3; do :; done; kill "$c" 2>/dev/null) >/dev/null 2>&1 & w=$!
wait "$c"; s=$?
kill "$w" 2>/dev/null
exit "$s"`

// runUntilStopped runs a command that ends when ctx does (untilClosed): its channel's input is held
// open while it runs and closed when it is stopped. (An empty input would end it at once; a pipe
// copied in by the session would hold Session.Wait, which waits for its input to be copied.)
func (h *Host) runUntilStopped(ctx context.Context, args ...string) error {
	cmd := "sh -c " + quote(untilClosed) + " sh"
	for _, a := range args {
		cmd += " " + quote(a)
	}
	if h.sh == nil {
		return errNoCommands
	}
	var stderr bytes.Buffer
	r, stdin, err := h.sh.start(cmd, nil, io.Discard, &stderr, true)
	if err != nil {
		return err
	}
	exited := make(chan error, 1)
	go func() { exited <- r.wait() }()
	select {
	case err = <-exited:
		stdin.Close()
	case <-ctx.Done():
		// The end of its input ends the command; it is waited for, so what it made can be removed.
		stdin.Close()
		<-exited
		return ctx.Err()
	}
	if err != nil {
		if msg := strings.TrimSpace(stderr.String()); msg != "" {
			return errors.New(firstLine(msg))
		}
	}
	return err
}

// Place puts paths into folder dir as how says, a name taken there doing what conflict says
// (asking through ask); what was done before a failure or a stop stays done, and is returned.
func (h *Host) Place(ctx context.Context, paths []string, dir string, how How, conflict Conflict,
	ask Asker) ([]Change, error) {
	dir = h.Expand(dir)
	devices, err := h.devices(append([]string{dir}, paths...))
	if err != nil {
		return nil, err
	}
	r := &resolver{conflict: conflict, ask: ask}
	var changes []Change
	for i, src := range paths {
		src = h.Expand(src)
		if dir == src || strings.HasPrefix(dir, src+"/") {
			return changes, fmt.Errorf("%q cannot go into itself", path.Base(src))
		}
		sameDisk := devices[i+1] == devices[0]
		move := how == Moving || how == Placing && sameDisk
		if move && path.Dir(src) == dir {
			continue // already there
		}
		to := path.Join(dir, path.Base(src))
		replaced := ""
		if h.exists(to) {
			if to == src {
				to = h.freeName(dir, path.Base(src)) // a duplicate
			} else {
				choice, err := r.decide(ctx, Taken{Incoming: h.entry(src), Existing: h.entry(to), Folder: dir,
					Remaining: len(paths) - i - 1})
				if err != nil {
					return changes, err
				}
				switch choice {
				case ChooseSkip:
					continue
				case ChooseKeepBoth:
					to = h.freeName(dir, path.Base(src))
				case ChooseReplace:
					if replaced, err = h.trashFor(ctx, to, src); err != nil {
						return changes, err
					}
				default:
					return changes, ErrStopped
				}
			}
		}
		copied, err := h.put(ctx, src, to, move, sameDisk)
		if err != nil {
			if copied {
				// Whole at its place, though the original could not be removed: a copy.
				changes = append(changes, Change{From: src, To: to, Replaced: replaced})
			} else if replaced != "" {
				h.putBackOne(replaced, to)
			}
			if ctx.Err() != nil {
				return changes, ctx.Err()
			}
			return changes, fmt.Errorf("%s: %w", path.Base(src), err)
		}
		changes = append(changes, Change{From: src, To: to, Moved: move, Replaced: replaced})
	}
	return changes, nil
}

// PlaceExact copies or moves each of paths to exactly the path beside it in exact (an undo, a
// redo), making its folder when gone; a path taken is refused, never replaced.
func (h *Host) PlaceExact(ctx context.Context, paths, exact []string, move bool) ([]Change, error) {
	if len(paths) != len(exact) {
		return nil, errors.New("each item needs its own place")
	}
	var changes []Change
	for i, src := range paths {
		src, to := h.Expand(src), h.Expand(exact[i])
		if to == src {
			continue
		}
		if to == "/" || strings.HasPrefix(to, src+"/") {
			return changes, fmt.Errorf("%q cannot go into itself", path.Base(src))
		}
		if h.exists(to) {
			return changes, fmt.Errorf("%q is taken in %s", path.Base(to), path.Dir(to))
		}
		if err := h.mkdirAll(path.Dir(to)); err != nil {
			return changes, err
		}
		devices, err := h.devices([]string{src, path.Dir(to)})
		if err != nil {
			return changes, err
		}
		copied, err := h.put(ctx, src, to, move, devices[0] == devices[1])
		if err != nil {
			if copied {
				changes = append(changes, Change{From: src, To: to})
			}
			if ctx.Err() != nil {
				return changes, ctx.Err()
			}
			return changes, fmt.Errorf("%s: %w", path.Base(src), err)
		}
		changes = append(changes, Change{From: src, To: to, Moved: move})
	}
	return changes, nil
}

// put copies or moves src to to, a path not taken: a move within one disk is a rename; otherwise
// a copy, then for a move the original removed. copied says the copy is whole at to, though an
// error may follow it (the original could not be removed).
func (h *Host) put(ctx context.Context, src, to string, move, sameDisk bool) (copied bool, err error) {
	if move && sameDisk {
		return false, h.rename(src, to)
	}
	var copyErr error
	if h.sh == nil {
		copyErr = h.copyHere(ctx, src, to)
	} else {
		copyErr = h.runUntilStopped(ctx, "cp", "-a", "--", src, to)
	}
	if copyErr != nil {
		// A copy cut short is not left behind looking whole.
		_ = h.removeTree(context.Background(), to)
		return false, copyErr
	}
	if move {
		// The copy is whole: the original goes, not to be stopped half way.
		if err := h.removeTree(context.Background(), src); err != nil {
			return true, fmt.Errorf("copied, but the original could not be removed: %w", err)
		}
	}
	return true, nil
}

// trashFor puts existing in the Trash, so that src can take its name (a Replace), and returns
// where it went there. A folder holding src is never replaced by it.
func (h *Host) trashFor(ctx context.Context, existing, src string) (string, error) {
	if strings.HasPrefix(src, existing+"/") {
		return "", fmt.Errorf("%q cannot be replaced by an item inside it", path.Base(existing))
	}
	went, err := h.Trash(ctx, []string{existing})
	if err != nil || len(went) != 1 {
		if err == nil {
			err = errors.New("the Trash did not take it")
		}
		return "", fmt.Errorf("%q could not be replaced: %w", path.Base(existing), err)
	}
	return went[0].To, nil
}

// resolver decides the names taken through one change.
type resolver struct {
	conflict Conflict
	ask      Asker
	// decided: the user's answer holds for the rest of the change.
	decided bool
	choice  Choice
}

func (r *resolver) decide(ctx context.Context, t Taken) (Choice, error) {
	switch r.conflict {
	case KeepBoth:
		return ChooseKeepBoth, nil
	case Replace:
		return ChooseReplace, nil
	case Skip:
		return ChooseSkip, nil
	}
	if r.decided {
		return r.choice, nil
	}
	if r.ask == nil {
		return ChooseKeepBoth, nil
	}
	choice, all, err := r.ask(ctx, t)
	if err != nil {
		return ChooseStop, err
	}
	if all {
		r.decided, r.choice = true, choice
	}
	return choice, nil
}

// freeName is name in dir, or "name 2", "name 3"… when it is taken (so a copy into an item's own
// folder is "name 2", as the Finder names a duplicate).
func (h *Host) freeName(dir, name string) string {
	for n := 1; ; n++ {
		p := path.Join(dir, numbered(name, n))
		if !h.exists(p) {
			return p
		}
	}
}

// devices is the disk each path is on (stat's %d), in order: what tells a move that can be a
// rename from one that must copy.
func (h *Host) devices(paths []string) ([]string, error) {
	if d, ok := h.fs.(diskTeller); ok && h.sh == nil {
		out := make([]string, len(paths))
		for i, p := range paths {
			n, err := d.disk(h.Expand(p))
			if err != nil {
				return nil, describe(err, h.Expand(p))
			}
			out[i] = strconv.FormatUint(n, 10)
		}
		return out, nil
	}
	cmd := "sh -c " + quote(device+`; for p; do dev "$p" || exit 1; done`) + " sh"
	for _, p := range paths {
		cmd += " " + quote(h.Expand(p))
	}
	out, err := h.run(nil, cmd)
	if err != nil {
		return nil, err
	}
	got := lines(out)
	if len(got) != len(paths) {
		return nil, fmt.Errorf("the host named %d disks for %d items", len(got), len(paths))
	}
	return got, nil
}
