// ziptar.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: Compress and Extract where no command runs (the iPad's own files;
// Docs/design/03-FILES.md §2.1): a zip made with Go's archive/zip, and a zip or a tar — plain, gzip
// or bzip2, which Go reads — taken apart into the staging folder archives.go then checks and moves
// into place.
//
// Notes:
// - A zip keeps a link as a link (zip -y's), a folder as its "name/" entry, each file's bits and
//   time.
// - Taking apart writes only inside the staging folder: a name is cleaned of a leading "/" and
//   "./", and one that climbs out with ".." is left out, as unzip and python3 keep it inside or
//   bsdtar refuses it; links are made as written and those pointing outside are removed after
//   (makeSafe), with set-id bits; pipes, devices and hard links are never made.
// - A Mac's metadata of an item is left out: a tar the Mac's tar made holds "._<name>" beside each
//   item (AppleDouble, its extended attributes; seen 2026-10-25, "._photos" beside "photos/"),
//   which the Mac's bsdtar turns back into attributes and Go would make files of; a zip the Finder
//   made holds them under "__MACOSX/". The device keeps no attributes from an archive.
// - A tar compressed another way (xz, zstd) is refused and said: Go reads neither.

//go:build unix

package files

import (
	"archive/tar"
	"archive/zip"
	"compress/bzip2"
	"compress/gzip"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strings"
	"time"
)

// zipHere writes names, items of folder dir, into a new zip file part.
func (h *Host) zipHere(ctx context.Context, dir string, names []string, part string) error {
	f, err := h.fs.OpenFile(part, os.O_WRONLY|os.O_CREATE|os.O_EXCL)
	if err != nil {
		return describe(err, part)
	}
	w := zip.NewWriter(f)
	for _, name := range names {
		if err = h.zipItem(ctx, w, path.Join(dir, name), name); err != nil {
			break
		}
	}
	if cerr := w.Close(); err == nil {
		err = cerr
	}
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	return err
}

// zipItem adds p to w as name, and all below it.
func (h *Host) zipItem(ctx context.Context, w *zip.Writer, p, name string) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	info, err := h.fs.Lstat(p)
	if err != nil {
		return describe(err, p)
	}
	header, err := zip.FileInfoHeader(info)
	if err != nil {
		return err
	}
	header.Name = name
	switch {
	case info.Mode()&os.ModeSymlink != 0:
		target, err := h.fs.ReadLink(p)
		if err != nil {
			return describe(err, p)
		}
		out, err := w.CreateHeader(header)
		if err != nil {
			return err
		}
		_, err = io.WriteString(out, target)
		return err
	case info.IsDir():
		header.Name += "/"
		header.Method = zip.Store
		if _, err := w.CreateHeader(header); err != nil {
			return err
		}
		entries, err := h.fs.ReadDir(p)
		if err != nil {
			return describe(err, p)
		}
		for _, e := range entries {
			if err := h.zipItem(ctx, w, path.Join(p, e.Name()), name+"/"+e.Name()); err != nil {
				return err
			}
		}
		return nil
	case info.Mode().IsRegular():
		header.Method = zip.Deflate
		out, err := w.CreateHeader(header)
		if err != nil {
			return err
		}
		in, err := h.fs.Open(p)
		if err != nil {
			return describe(err, p)
		}
		defer in.Close()
		_, err = io.Copy(out, &counting{ctx: ctx, r: in})
		return err
	}
	return nil // a pipe, a socket or a device has nothing to keep
}

// unpackHere takes archive (its extension ext, a zip or not) apart into the folder stage.
func (h *Host) unpackHere(ctx context.Context, archive, ext string, isZip bool, stage string) error {
	f, err := h.fs.Open(archive)
	if err != nil {
		return describe(err, archive)
	}
	defer f.Close()
	if isZip {
		at, ok := f.(io.ReaderAt)
		if !ok {
			return errors.New("this file cannot be read as a zip here")
		}
		st, err := f.Stat()
		if err != nil {
			return describe(err, archive)
		}
		z, err := zip.NewReader(at, st.Size())
		if err != nil {
			return fmt.Errorf("%q is not a zip this can read: %w", path.Base(archive), err)
		}
		for _, e := range z.File {
			if err := h.unpackZipEntry(ctx, e, stage); err != nil {
				return err
			}
		}
		return nil
	}
	var r io.Reader = f
	switch strings.ToLower(ext) {
	case ".tar.gz", ".tgz":
		gz, err := gzip.NewReader(f)
		if err != nil {
			return fmt.Errorf("%q is not a gzip this can read: %w", path.Base(archive), err)
		}
		defer gz.Close()
		r = gz
	case ".tar.bz2", ".tbz2", ".tbz":
		r = bzip2.NewReader(f)
	case ".tar":
	default:
		return fmt.Errorf("%q is compressed in a way this device cannot open (it opens zip, tar, gzip and bzip2)",
			path.Base(archive))
	}
	tr := tar.NewReader(&counting{ctx: ctx, r: r})
	for {
		header, err := tr.Next()
		if err == io.EOF {
			return nil
		}
		if err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			return fmt.Errorf("%q could not be read: %w", path.Base(archive), err)
		}
		name, ok := insideName(header.Name)
		if !ok {
			continue
		}
		p := path.Join(stage, name)
		mode := header.FileInfo().Mode()
		switch header.Typeflag {
		case tar.TypeDir:
			err = h.fs.MkdirAll(p)
		case tar.TypeReg:
			err = h.unpackFile(ctx, tr, p, mode, header.ModTime)
		case tar.TypeSymlink:
			err = h.unpackLink(p, header.Linkname)
		default:
			continue // hard links, pipes and devices are never made
		}
		if err != nil {
			return err
		}
	}
}

func (h *Host) unpackZipEntry(ctx context.Context, e *zip.File, stage string) error {
	name, ok := insideName(e.Name)
	if !ok {
		return nil
	}
	p := path.Join(stage, name)
	mode := e.Mode()
	switch {
	case mode.IsDir() || strings.HasSuffix(e.Name, "/"):
		return h.fs.MkdirAll(p)
	case mode&os.ModeSymlink != 0:
		r, err := e.Open()
		if err != nil {
			return err
		}
		target, err := io.ReadAll(io.LimitReader(r, 4096))
		r.Close()
		if err != nil {
			return err
		}
		return h.unpackLink(p, string(target))
	case mode.IsRegular():
		r, err := e.Open()
		if err != nil {
			return err
		}
		defer r.Close()
		return h.unpackFile(ctx, r, p, mode, e.Modified)
	}
	return nil
}

// unpackFile writes one file of an archive at p, its folder made, with mode's bits and its time.
func (h *Host) unpackFile(ctx context.Context, r io.Reader, p string, mode os.FileMode, modified time.Time) error {
	if err := h.fs.MkdirAll(path.Dir(p)); err != nil {
		return describe(err, path.Dir(p))
	}
	out, err := h.fs.OpenFile(p, os.O_WRONLY|os.O_CREATE|os.O_TRUNC)
	if err != nil {
		return describe(err, p)
	}
	_, err = io.Copy(out, &counting{ctx: ctx, r: r})
	if cerr := out.Close(); err == nil {
		err = cerr
	}
	if err != nil {
		return err
	}
	if err := h.fs.Chmod(p, mode.Perm()); err != nil {
		return describe(err, p)
	}
	if !modified.IsZero() {
		_ = h.fs.Chtimes(p, time.Now(), modified)
	}
	return nil
}

func (h *Host) unpackLink(p, target string) error {
	if err := h.fs.MkdirAll(path.Dir(p)); err != nil {
		return describe(err, path.Dir(p))
	}
	_ = h.fs.Remove(p) // a second entry of one name replaces the first, as tar does
	return h.fs.Symlink(target, p)
}

// insideName is an archive's name for an item made relative and clean; false when it would climb
// out of the folder it is taken apart into, is a Mac's metadata, or names nothing.
func insideName(name string) (string, bool) {
	name = strings.TrimLeft(strings.ReplaceAll(name, "\\", "/"), "/")
	for i, part := range strings.Split(name, "/") {
		if part == ".." || i == 0 && part == "__MACOSX" {
			return "", false
		}
	}
	if strings.HasPrefix(path.Base(name), "._") {
		return "", false // a Mac's metadata of the item beside it (see the notes)
	}
	name = path.Clean(name)
	if name == "." || name == "" {
		return "", false
	}
	return name, true
}
