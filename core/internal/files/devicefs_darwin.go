// devicefs_darwin.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-25
//
// Purpose: the device's files on the Mac and the iPad (devicefs.go): a rename that refuses an item
// at its target (renamex_np's RENAME_EXCL), an APFS clone (clonefile, a folder's whole tree in one
// call), and the inode's change time.

package files

import (
	"syscall"

	"golang.org/x/sys/unix"
)

func renameNoReplace(from, to string) error {
	return unix.RenamexNp(from, to, unix.RENAME_EXCL)
}

// cloneItem clones from, a file, a link or a folder with all below it, to the path to, not taken.
// Links are cloned as links (CLONE_NOFOLLOW).
func cloneItem(from, to string) error {
	return unix.Clonefile(from, to, unix.CLONE_NOFOLLOW)
}

func changeTime(st *syscall.Stat_t) int64 { return st.Ctimespec.Sec }
