// fsys.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-12-05
//
// Purpose: what a Host reads and writes its files through (Docs/design/03-FILES.md §2.1): a host's
// SFTP session, or this device's own files (Go's os), behind one interface, so the file manager's
// work is written once for both.
//
// Notes:
// - Rename never replaces an item already at its target (OpenSSH's SFTP rename refuses it, and the
//   code relies on that to never lose a file made meanwhile); PosixRename does, in one step.
// - Remove removes a file, a link or an empty folder.
// - The device's ReadDir gives each entry as Lstat would (a link as a link), as SFTP's READDIR does.
// - What only the device can say — the disk an item is on, its owner's names, an APFS clone — is
//   asked through the optional interfaces below; SFTP says none of it.
// - A host's file opened for writing takes what io.Copy gives with up to 64 of SFTP's 32 KB blocks
//   in flight (pipelined), not one per round trip: over a phone's 120 ms that was 260 KB/s at most.
//   A write that fails can leave a hole before the end, so every copy into a host's file writes a
//   hidden name and removes it on failure (an upload, a copy between places).
//   A file's Write (a text saved) still sends one block at a time.

//go:build unix

package files

import (
	"io"
	"os"
	"time"

	"github.com/pkg/sftp"
)

// file is an open file of a Host.
type file interface {
	io.ReadWriteSeeker
	io.Closer
	Stat() (os.FileInfo, error)
}

// fileSystem is a Host's files.
type fileSystem interface {
	Stat(p string) (os.FileInfo, error)
	Lstat(p string) (os.FileInfo, error)
	ReadDir(p string) ([]os.FileInfo, error)
	ReadLink(p string) (string, error)
	Symlink(target, p string) error
	Mkdir(p string) error
	MkdirAll(p string) error
	Chmod(p string, mode os.FileMode) error
	Chtimes(p string, atime, mtime time.Time) error
	Open(p string) (file, error)
	// OpenFile opens p with os.O_* flags; a file made has mode 0666 less the umask.
	OpenFile(p string, flag int) (file, error)
	Rename(from, to string) error
	PosixRename(from, to string) error
	Remove(p string) error
	Close() error
}

// diskTeller says which disk an item is on, by a number only equal for one disk.
type diskTeller interface {
	disk(p string) (uint64, error)
}

// ownerTeller says an item's owner and group by name, its owner's id, and its inode's last change.
type ownerTeller interface {
	owner(info os.FileInfo) (owner, group string, uid, changed int64, ok bool)
}

// cloner makes to a copy of from that shares its blocks (an APFS clone): instant, and everything of
// the item kept. It fails where the disk cannot, or from and to are on two disks.
type cloner interface {
	clone(from, to string) error
}

// sftpFiles is a host's files over its SFTP session.
type sftpFiles struct{ c *sftp.Client }

func (s sftpFiles) Stat(p string) (os.FileInfo, error)      { return s.c.Stat(p) }
func (s sftpFiles) Lstat(p string) (os.FileInfo, error)     { return s.c.Lstat(p) }
func (s sftpFiles) ReadDir(p string) ([]os.FileInfo, error) { return s.c.ReadDir(p) }
func (s sftpFiles) ReadLink(p string) (string, error)       { return s.c.ReadLink(p) }
func (s sftpFiles) Symlink(target, p string) error          { return s.c.Symlink(target, p) }
func (s sftpFiles) Mkdir(p string) error                    { return s.c.Mkdir(p) }
func (s sftpFiles) MkdirAll(p string) error                 { return s.c.MkdirAll(p) }
func (s sftpFiles) Chmod(p string, mode os.FileMode) error  { return s.c.Chmod(p, mode) }
func (s sftpFiles) Chtimes(p string, a, m time.Time) error  { return s.c.Chtimes(p, a, m) }
func (s sftpFiles) Rename(from, to string) error            { return s.c.Rename(from, to) }
func (s sftpFiles) PosixRename(from, to string) error       { return s.c.PosixRename(from, to) }
func (s sftpFiles) Close() error                            { return s.c.Close() }

func (s sftpFiles) Open(p string) (file, error) {
	f, err := s.c.Open(p)
	if err != nil {
		return nil, err
	}
	return f, nil
}

func (s sftpFiles) OpenFile(p string, flag int) (file, error) {
	f, err := s.c.OpenFile(p, flag)
	if err != nil {
		return nil, err
	}
	return pipelined{f}, nil
}

// pipelined is a host's file that io.Copy writes with many blocks in flight (see the notes).
type pipelined struct{ *sftp.File }

// ReadFrom writes what r gives at the file's offset, as many blocks at once as SFTP allows.
func (f pipelined) ReadFrom(r io.Reader) (int64, error) { return f.File.ReadFromWithConcurrency(r, 0) }

// Remove is SFTP's for a file or a link, and RMDIR for a folder.
func (s sftpFiles) Remove(p string) error { return s.c.Remove(p) }

// uidOf is the owner's id SFTP gives with an item's attributes; false when it gives none.
func uidOf(info os.FileInfo) (int64, bool) {
	if st, ok := info.Sys().(*sftp.FileStat); ok {
		return int64(st.UID), true
	}
	return 0, false
}
