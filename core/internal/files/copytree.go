// copytree.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: an item copied, or removed, file by file through a Host's file system
// (Docs/design/03-FILES.md §2.1): what `cp -a` and `rm -rf` do on a host, done in Go where no
// command runs (the iPad's own files), and the copy between two places, each a host or this device
// (between.go).
//
// Notes:
// - A copy is cp -a's: a folder with all below it, each file with its permission bits and time, a
//   link as a link (never followed); pipes, sockets and devices are left out. A folder's time is set
//   after what is in it was made, which would change it.
// - On one disk of the device an APFS clone is tried first (cloner): instant, and everything of the
//   item kept, its extended attributes too. A copy file by file keeps the bits and times only.
// - Both stop at the next file or block when ctx ends; what the copy made is then the caller's to
//   remove.

//go:build unix

package files

import (
	"context"
	"io"
	"os"
	"path"
	"time"
)

// copyItem copies src of from to dst of to, a path not taken there; progress gets the bytes copied
// so far by this copy, added to done.
func copyItem(ctx context.Context, from fileSystem, src string, to fileSystem, dst string, done *int64,
	progress func(int64)) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	info, err := from.Lstat(src)
	if err != nil {
		return describe(err, src)
	}
	mode := info.Mode()
	switch {
	case mode&os.ModeSymlink != 0:
		target, err := from.ReadLink(src)
		if err != nil {
			return describe(err, src)
		}
		return to.Symlink(target, dst)
	case info.IsDir():
		if err := to.Mkdir(dst); err != nil {
			return describe(err, dst)
		}
		entries, err := from.ReadDir(src)
		if err != nil {
			return describe(err, src)
		}
		for _, e := range entries {
			if err := copyItem(ctx, from, path.Join(src, e.Name()), to, path.Join(dst, e.Name()), done, progress); err != nil {
				return err
			}
		}
	case mode.IsRegular():
		if err := copyFile(ctx, from, src, to, dst, done, progress); err != nil {
			return err
		}
	default:
		return nil // a pipe, a socket or a device: left out, as cp -a leaves a copy of none
	}
	if err := to.Chmod(dst, fileMode(permissions(mode))); err != nil {
		return describe(err, dst)
	}
	if err := to.Chtimes(dst, time.Now(), info.ModTime()); err != nil {
		return describe(err, dst)
	}
	return nil
}

// copyFile copies one regular file's bytes.
func copyFile(ctx context.Context, from fileSystem, src string, to fileSystem, dst string, done *int64,
	progress func(int64)) error {
	in, err := from.Open(src)
	if err != nil {
		return describe(err, src)
	}
	defer in.Close()
	out, err := to.OpenFile(dst, os.O_WRONLY|os.O_CREATE|os.O_EXCL)
	if err != nil {
		return describe(err, dst)
	}
	base := *done
	r := &counting{ctx: ctx, r: in, progress: func(n int64) {
		*done = base + n
		if progress != nil {
			progress(*done)
		}
	}}
	_, err = io.Copy(out, r)
	if cerr := out.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = ctx.Err()
	}
	return err
}

// removeItem removes p and all below it, links not followed (rm -rf's), stopping when ctx ends; an
// item already gone is no error.
func removeItem(ctx context.Context, fs fileSystem, p string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	info, err := fs.Lstat(p)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return describe(err, p)
	}
	if info.IsDir() {
		entries, err := fs.ReadDir(p)
		if err != nil {
			return describe(err, p)
		}
		for _, e := range entries {
			if err := removeItem(ctx, fs, path.Join(p, e.Name())); err != nil {
				return err
			}
		}
	}
	if err := fs.Remove(p); err != nil && !os.IsNotExist(err) {
		return describe(err, p)
	}
	return nil
}

// removeTree removes p with all below it: the host's rm -rf, or Go's where no command runs. It
// stops when ctx ends.
func (h *Host) removeTree(ctx context.Context, p string) error {
	if h.sh == nil {
		return removeItem(ctx, h.fs, p)
	}
	return h.runUntilStopped(ctx, "rm", "-rf", "--", p)
}

// copyHere copies src to to on this Host without a command: a clone where the disk makes one, else
// file by file.
func (h *Host) copyHere(ctx context.Context, src, to string) error {
	if err := ctx.Err(); err != nil {
		return err // a clone does not look at ctx
	}
	if c, ok := h.fs.(cloner); ok {
		if c.clone(src, to) == nil {
			return nil
		}
		// to was not taken: whatever a clone that failed left there is its own.
		if err := removeItem(context.Background(), h.fs, to); err != nil {
			return err
		}
	}
	var done int64
	return copyItem(ctx, h.fs, src, h.fs, to, &done, nil)
}
