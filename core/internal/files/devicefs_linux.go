// devicefs_linux.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-25
//
// Purpose: the device's files where the core's tests may run on Linux (devicefs.go): a rename that
// refuses an item at its target (renameat2's RENAME_NOREPLACE), and the inode's change time. Linux
// has no clone of a folder's tree in one call, so a copy is always made file by file.

package files

import (
	"errors"
	"syscall"

	"golang.org/x/sys/unix"
)

func renameNoReplace(from, to string) error {
	return unix.Renameat2(unix.AT_FDCWD, from, unix.AT_FDCWD, to, unix.RENAME_NOREPLACE)
}

func cloneItem(from, to string) error { return errors.ErrUnsupported }

func changeTime(st *syscall.Stat_t) int64 { return st.Ctim.Sec }
