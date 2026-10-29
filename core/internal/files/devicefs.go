// devicefs.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: this device's own files as a Host's (Docs/design/03-FILES.md §2.1): Go's os, so the file
// manager shows the Mac, or what iOS lets the app reach on the iPad, as it shows a host.
//
// Notes:
// - Rename refuses an item already at the target in the same call (renameNoReplace, per system),
//   never a look first and a rename after, which a file made in between would be lost to.
// - A file made has mode 0666 less the umask, as SFTP's server makes it.
// - The disk an item is on is stat's st_dev; the owner's names are looked up from its ids, and are
//   the ids written out when the system has no name for them.

//go:build unix

package files

import (
	"os"
	"os/user"
	"strconv"
	"syscall"
	"time"
)

// deviceFiles is this device's files.
type deviceFiles struct{}

func (deviceFiles) Stat(p string) (os.FileInfo, error)     { return os.Stat(p) }
func (deviceFiles) Lstat(p string) (os.FileInfo, error)    { return os.Lstat(p) }
func (deviceFiles) ReadLink(p string) (string, error)      { return os.Readlink(p) }
func (deviceFiles) Symlink(target, p string) error         { return os.Symlink(target, p) }
func (deviceFiles) Mkdir(p string) error                   { return os.Mkdir(p, 0o777) }
func (deviceFiles) MkdirAll(p string) error                { return os.MkdirAll(p, 0o777) }
func (deviceFiles) Chmod(p string, mode os.FileMode) error { return os.Chmod(p, mode) }
func (deviceFiles) Chtimes(p string, a, m time.Time) error { return os.Chtimes(p, a, m) }
func (deviceFiles) Rename(from, to string) error           { return renameNoReplace(from, to) }
func (deviceFiles) PosixRename(from, to string) error      { return os.Rename(from, to) }
func (deviceFiles) Remove(p string) error                  { return os.Remove(p) }
func (deviceFiles) Close() error                           { return nil }

func (deviceFiles) ReadDir(p string) ([]os.FileInfo, error) {
	entries, err := os.ReadDir(p)
	if err != nil {
		return nil, err
	}
	infos := make([]os.FileInfo, 0, len(entries))
	for _, e := range entries {
		info, err := e.Info() // Lstat's, as READDIR's
		if err != nil {
			continue // gone since the folder was read
		}
		infos = append(infos, info)
	}
	return infos, nil
}

func (deviceFiles) Open(p string) (file, error) {
	f, err := os.Open(p)
	if err != nil {
		return nil, err
	}
	return f, nil
}

func (deviceFiles) OpenFile(p string, flag int) (file, error) {
	f, err := os.OpenFile(p, flag, 0o666)
	if err != nil {
		return nil, err
	}
	return f, nil
}

func (deviceFiles) disk(p string) (uint64, error) {
	info, err := os.Lstat(p)
	if err != nil {
		return 0, err
	}
	st, ok := info.Sys().(*syscall.Stat_t)
	if !ok {
		return 0, os.ErrInvalid
	}
	return uint64(st.Dev), nil //nolint:unconvert // Dev is int32 on Darwin, uint64 on Linux
}

func (deviceFiles) owner(info os.FileInfo) (string, string, int64, int64, bool) {
	st, ok := info.Sys().(*syscall.Stat_t)
	if !ok {
		return "", "", 0, 0, false
	}
	uid, gid := strconv.FormatUint(uint64(st.Uid), 10), strconv.FormatUint(uint64(st.Gid), 10)
	owner, group := uid, gid
	if u, err := user.LookupId(uid); err == nil {
		owner = u.Username
	}
	if g, err := user.LookupGroupId(gid); err == nil {
		group = g.Name
	}
	return owner, group, int64(st.Uid), changeTime(st), true
}

func (deviceFiles) clone(from, to string) error { return cloneItem(from, to) }
