// read.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: part of a host's file for the file manager's text viewer (Docs/design/03-FILES.md §2): a
// script or a config file read whole, a log's end, and what a followed log grew by — over SFTP.
//
// Notes:
// - At most ReadLimit bytes are read at once: the viewer shows a large file's first or last part
//   and says so.
// - A part is text when its first 8 KiB hold no NUL and are UTF-8 (sdfile's rule, sdfile.md §2), a
//   character cut by either end of the part allowed: a log's end may start in the middle of one.

package files

import (
	"errors"
	"io"
	"unicode/utf8"
)

// ReadLimit is the most read of a file at once.
const ReadLimit = 8 << 20

// Part is what Read read: the bytes from Offset, and the file's size and last change (Unix seconds).
type Part struct {
	Data           []byte
	Offset         int64
	Size, Modified int64
	Text           bool
}

// Read reads at most limit bytes of p from offset; a negative offset counts back from its end.
func (h *Host) Read(p string, offset, limit int64) (Part, error) {
	if h.fs == nil {
		return Part{}, ErrNoSFTP
	}
	p = h.Expand(p)
	if limit <= 0 || limit > ReadLimit {
		limit = ReadLimit
	}
	f, err := h.fs.Open(p)
	if err != nil {
		return Part{}, describe(err, p)
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return Part{}, describe(err, p)
	}
	if st.IsDir() {
		return Part{}, errors.New(p + " is a folder")
	}
	out := Part{Size: st.Size(), Modified: st.ModTime().Unix()}
	if offset < 0 {
		offset = max(out.Size+offset, 0)
	}
	offset = min(offset, out.Size)
	if _, err := f.Seek(offset, io.SeekStart); err != nil {
		return Part{}, err
	}
	data, err := io.ReadAll(io.LimitReader(f, limit))
	if err != nil {
		return Part{}, describe(err, p)
	}
	out.Data, out.Offset, out.Text = data, offset, LooksLikeText(data)
	return out, nil
}

// LooksLikeText says whether data's first 8 KiB hold no NUL and are UTF-8, a character cut at
// either end allowed.
func LooksLikeText(data []byte) bool {
	head := data[:min(len(data), 8<<10)]
	for _, b := range head {
		if b == 0 {
			return false
		}
	}
	// A character cut at the start: continuation bytes skipped (at most three).
	for i := 0; i < 3 && len(head) > 0 && head[0]&0xC0 == 0x80; i++ {
		head = head[1:]
	}
	for len(head) > 0 {
		r, size := utf8.DecodeRune(head)
		if r == utf8.RuneError && size <= 1 {
			// Cut at the end: a start of a character with too few bytes after it.
			return !utf8.FullRune(head) && len(head) < utf8.UTFMax
		}
		head = head[size:]
	}
	return true
}
