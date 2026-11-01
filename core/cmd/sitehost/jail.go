// jail.go
// Author: Kennt Kim
// Created: 2026-11-01 · Last updated: 2026-11-01
//
// Purpose: the demo host's files over SFTP, fenced: the demo home is itself, and every other path is
// a root of the demo's own, so the pictures of the app's Files show no folder or disk of this Mac.
// The app lists a Mac's disks from /Volumes and its places from / (core/internal/files/places.go);
// served as they are, they named this Mac's own volumes (2026-11-01).
//
// Notes:
// - real() maps a client's path: the home and what is under it to themselves; anything else to the
//   same path under root. Paths are cleaned first, so ".." cannot climb out of either.
// - root holds Users/Shared/<home's name> (so the home shows where it is) and Volumes/Archive (a disk
//   of the demo's); sitehost makes them at start.
// - Links are not made and not read: a link could point out of the fence.

package main

import (
	"errors"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"

	"github.com/pkg/sftp"
)

type jail struct {
	root string // the demo's own root, a folder of sitehost's
	home string // the demo home, served as itself
}

// real is where a client's path is on this Mac.
func (j jail) real(p string) string {
	p = path.Clean("/" + p)
	if p == j.home || strings.HasPrefix(p, j.home+"/") {
		return p
	}
	return filepath.Join(j.root, filepath.FromSlash(p))
}

// handlers is pkg/sftp's request server's view of the fence.
func (j jail) handlers() sftp.Handlers {
	return sftp.Handlers{FileGet: j, FilePut: j, FileCmd: j, FileList: j}
}

func (j jail) Fileread(r *sftp.Request) (io.ReaderAt, error) {
	return os.Open(j.real(r.Filepath))
}

func (j jail) Filewrite(r *sftp.Request) (io.WriterAt, error) {
	return j.OpenFile(r)
}

func (j jail) OpenFile(r *sftp.Request) (sftp.WriterAtReaderAt, error) {
	f := r.Pflags()
	flags := os.O_RDONLY
	switch {
	case f.Read && f.Write:
		flags = os.O_RDWR
	case f.Write:
		flags = os.O_WRONLY
	}
	if f.Append {
		flags |= os.O_APPEND
	}
	if f.Creat {
		flags |= os.O_CREATE
	}
	if f.Trunc {
		flags |= os.O_TRUNC
	}
	if f.Excl {
		flags |= os.O_EXCL
	}
	return os.OpenFile(j.real(r.Filepath), flags, 0o644)
}

func (j jail) Filecmd(r *sftp.Request) error {
	switch r.Method {
	case "Setstat":
		attrs, flags := r.Attributes(), r.AttrFlags()
		target := j.real(r.Filepath)
		if flags.Size {
			if err := os.Truncate(target, int64(attrs.Size)); err != nil {
				return err
			}
		}
		if flags.Permissions {
			if err := os.Chmod(target, attrs.FileMode().Perm()); err != nil {
				return err
			}
		}
		if flags.Acmodtime {
			return os.Chtimes(target, attrs.AccessTime(), attrs.ModTime())
		}
		return nil
	case "Rename":
		return os.Rename(j.real(r.Filepath), j.real(r.Target))
	case "Rmdir", "Remove":
		return os.Remove(j.real(r.Filepath))
	case "Mkdir":
		return os.Mkdir(j.real(r.Filepath), 0o755)
	}
	return sftp.ErrSSHFxOpUnsupported
}

func (j jail) PosixRename(r *sftp.Request) error {
	return os.Rename(j.real(r.Filepath), j.real(r.Target))
}

func (j jail) Filelist(r *sftp.Request) (sftp.ListerAt, error) {
	switch r.Method {
	case "List":
		entries, err := os.ReadDir(j.real(r.Filepath))
		if err != nil {
			return nil, err
		}
		infos := make([]os.FileInfo, 0, len(entries))
		for _, entry := range entries {
			if info, err := entry.Info(); err == nil {
				infos = append(infos, info)
			}
		}
		return listing(infos), nil
	case "Stat":
		info, err := os.Stat(j.real(r.Filepath))
		if err != nil {
			return nil, err
		}
		return listing{info}, nil
	}
	return nil, sftp.ErrSSHFxOpUnsupported
}

func (j jail) Lstat(r *sftp.Request) (sftp.ListerAt, error) {
	info, err := os.Lstat(j.real(r.Filepath))
	if err != nil {
		return nil, err
	}
	return listing{info}, nil
}

// listing is a directory's entries, or one file's, as pkg/sftp reads them.
type listing []os.FileInfo

func (l listing) ListAt(out []os.FileInfo, offset int64) (int, error) {
	if offset >= int64(len(l)) {
		return 0, io.EOF
	}
	n := copy(out, l[offset:])
	if n < len(out) || offset+int64(n) == int64(len(l)) {
		return n, io.EOF
	}
	return n, nil
}

// makeRoot makes the demo's own root: the home's place under Users, and a disk of the demo's.
func makeRoot(root, home string) error {
	return errors.Join(
		os.MkdirAll(filepath.Join(root, filepath.FromSlash(home)), 0o755),
		os.MkdirAll(filepath.Join(root, "Volumes", "Archive"), 0o755),
	)
}
