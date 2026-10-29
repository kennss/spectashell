// device.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: this device's own files as a Host (Docs/design/03-FILES.md §2.1), and its Trash where no
// command runs: the file manager shows the Mac, or what iOS lets the app reach on the iPad, as it
// shows a host, so files go between them and any host by the same work.
//
// Notes:
// - The Mac runs its own /bin/sh, so its Trash is the Finder's ~/.Trash, as a Mac host's is
//   (trash.go). The iPad runs none: its Trash is freedesktop.org's layout, a Linux host's, in a
//   folder the app names (a hidden .Trash in its Documents, which Files does not show), done here
//   in Go — items in files/, each with info/<name>.trashinfo, so Put Back knows where each came
//   from.
// - A record of an item from the folder the Trash is in is written relative to it, as the
//   specification writes a disk's own Trash's: iOS may move the app's folder at an update, so an
//   absolute path would name a place gone. Others (a folder picked in Files) are absolute.
// - A name taken in the Trash is "name 2", "name 3"…, as the script names it; a Trash Info file is
//   made with O_EXCL before the item moves, and removed when the move fails.
// - The device's offset from UTC is its own now, as the host's `date +%z` is asked once.

//go:build unix

package files

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

// Device is this device's files: home and downloads are the user's folders here (on the iPad, the
// app's Documents), trash the folder of the Trash where no command runs (empty on the Mac, whose
// Trash is the Finder's).
func Device(home, downloads, trash string) (*Host, error) {
	return newDevice(home, downloads, trash, localShell(), runtime.GOOS == "ios")
}

// newDevice is Device with its shell and confinement given (a test runs the iPad's way on the Mac).
func newDevice(home, downloads, trash string, sh shell, confined bool) (*Host, error) {
	for _, p := range []string{home, downloads} {
		if !filepath.IsAbs(p) {
			return nil, fmt.Errorf("the device's folders are named %q and %q", home, downloads)
		}
	}
	if sh == nil && !filepath.IsAbs(trash) {
		return nil, errors.New("the device's Trash needs a folder")
	}
	h := &Host{sh: sh, fs: deviceFiles{}, device: true, confined: confined,
		Home: filepath.Clean(home), Downloads: filepath.Clean(downloads), uidAsked: true, uid: int64(os.Getuid())}
	if sh == nil {
		h.trashHome = filepath.Clean(trash)
	}
	return h, nil
}

// trashHere is trashPlace without a command: the Trash's folders, made when missing.
func (h *Host) trashHere() (trashDirs, error) {
	t := trashDirs{files: path.Join(h.trashHome, "files"), info: path.Join(h.trashHome, "info")}
	_, t.offset = time.Now().Zone()
	for _, dir := range []string{t.files, t.info} {
		if err := h.fs.MkdirAll(dir); err != nil {
			return trashDirs{}, fmt.Errorf("making the Trash: %w", err)
		}
	}
	if err := h.fs.Chmod(h.trashHome, 0o700); err != nil {
		return trashDirs{}, fmt.Errorf("making the Trash: %w", err)
	}
	return t, nil
}

// trashItemsHere moves paths (made absolute and checked) into the Trash without a command: a
// change for each, those done before a failure included.
func (h *Host) trashItemsHere(paths []string) ([]Change, error) {
	t, err := h.trashPlace()
	if err != nil {
		return nil, err
	}
	disks, err := h.devices([]string{t.files})
	if err != nil {
		return nil, err
	}
	var changes []Change
	for _, p := range paths {
		if !h.exists(p) {
			return changes, fmt.Errorf("%s is gone", p)
		}
		on, err := h.devices([]string{p})
		if err != nil {
			return changes, err
		}
		if on[0] != disks[0] {
			return changes, fmt.Errorf("%s is on another disk than the Trash, so it cannot go there", p)
		}
		name := path.Base(p)
		for i := 2; h.exists(path.Join(t.files, name)) || h.exists(path.Join(t.info, name+".trashinfo")); i++ {
			name = fmt.Sprintf("%s %d", path.Base(p), i)
		}
		record := path.Join(t.info, name+".trashinfo")
		f, err := h.fs.OpenFile(record, os.O_WRONLY|os.O_CREATE|os.O_EXCL)
		if err != nil {
			return changes, describe(err, record)
		}
		written := p
		if rel, ok := strings.CutPrefix(p, path.Dir(h.trashHome)+"/"); ok {
			written = rel
		}
		_, err = fmt.Fprintf(f, "[Trash Info]\nPath=%s\nDeletionDate=%s\n", trashPath(written),
			time.Now().Format("2006-01-02T15:04:05"))
		if cerr := f.Close(); err == nil {
			err = cerr
		}
		to := path.Join(t.files, name)
		if err == nil {
			err = h.rename(p, to)
		}
		if err != nil {
			h.remove(record)
			return changes, describe(err, p)
		}
		changes = append(changes, Change{From: p, To: to, Moved: true})
	}
	return changes, nil
}

// trashRecordsHere reads the Trash's records without a command, by item name.
func (h *Host) trashRecordsHere(t trashDirs) map[string]trashRecord {
	records := map[string]trashRecord{}
	infos, err := h.fs.ReadDir(t.info)
	if err != nil {
		return records
	}
	for _, info := range infos {
		name, ok := strings.CutSuffix(info.Name(), ".trashinfo")
		if !ok || !info.Mode().IsRegular() {
			continue
		}
		text, err := h.readSmall(path.Join(t.info, info.Name()), 64<<10)
		if err != nil {
			continue
		}
		var r trashRecord
		for _, line := range strings.Split(text, "\n") {
			if v, ok := strings.CutPrefix(line, "Path="); ok && r.from == "" {
				from := strings.TrimSpace(v)
				if decoded, err := url.PathUnescape(from); err == nil {
					from = decoded
				}
				if !path.IsAbs(from) {
					from = path.Join(path.Dir(h.trashHome), from) // relative to the folder the Trash is in
				}
				r.from = path.Clean(from)
			} else if v, ok := strings.CutPrefix(line, "DeletionDate="); ok && r.at == 0 {
				r.at = trashTime(v, t.offset)
			}
		}
		records[name] = r
	}
	return records
}

// emptyHere deletes everything in the Trash, and its records, without a command.
func (h *Host) emptyHere(ctx context.Context, t trashDirs) error {
	for _, dir := range []string{t.files, t.info} {
		infos, err := h.fs.ReadDir(dir)
		if err != nil {
			if os.IsNotExist(err) {
				continue
			}
			return describe(err, dir)
		}
		for _, info := range infos {
			if dir == t.info && !strings.HasSuffix(info.Name(), ".trashinfo") {
				continue
			}
			if err := removeItem(ctx, h.fs, path.Join(dir, info.Name())); err != nil {
				return err
			}
		}
	}
	return nil
}
