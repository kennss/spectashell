// thumbs.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: small pictures of a host's files for the file manager's icon view
// (Docs/design/03-FILES.md §2): made on the host when it has a tool for them, so a folder of
// ComfyUI's outputs shows its pictures for a few kilobytes each; else the file itself, when small,
// for the device to scale.
//
// Notes:
// - sdfile's thumbnails were made by SiliconDesk's session on the host (libvips, its own
//   decoders, poppler); sdTerm has nothing of its own there, so it uses what the host has, in this
//   order: vipsthumbnail, ImageMagick (magick, convert), ffmpeg (which reads PNG, JPEG, WebP and
//   films: the GPU box has it and no ImageMagick, 2026-10-24), a Mac's sips, and poppler's pdftoppm
//   for PDF. Each writes a JPEG to its output; one that fails or writes nothing passes to the next.
// - Paths given to the tools are absolute, so none reads a name as one of its prefixes
//   (ImageMagick's "msl:", ffmpeg's protocols; ffmpeg's is also marked "file:").
// - Without a tool, a picture or a PDF of at most `wholeLimit` is sent whole; the device scales it
//   (ImageIO, PDFKit) and keeps only the small picture. A film needs ffmpeg.

package files

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"path"
	"strconv"
	"strings"
)

// wholeLimit is the largest file sent whole for the device to scale.
const wholeLimit = 16 << 20

// thumbLimit is the largest thumbnail taken from a tool: one larger is not a thumbnail.
const thumbLimit = 4 << 20

type thumbKind int

const (
	notPicture thumbKind = iota
	picture
	document
	film
)

func thumbKindOf(name string) thumbKind {
	switch strings.ToLower(strings.TrimPrefix(path.Ext(name), ".")) {
	case "png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "heic", "heif", "avif":
		return picture
	case "pdf":
		return document
	case "mp4", "mov", "m4v", "mkv", "webm", "avi":
		return film
	}
	return notPicture
}

// thumbTools are the commands that make a thumbnail of "$1" at most "$2" pixels on its longer
// side and write it, a JPEG, to standard output; the kinds each reads.
var thumbTools = []struct {
	tool  string
	kinds []thumbKind
	sh    string
}{
	{"vipsthumbnail", []thumbKind{picture, document},
		`t=$(mktemp -d) || exit 1; vipsthumbnail "$1" --size "$2x$2" -o "$t/t.jpg[Q=80]" >/dev/null 2>&1 && cat "$t/t.jpg"; s=$?; rm -rf "$t"; exit $s`},
	{"magick", []thumbKind{picture, document},
		`exec magick "$1[0]" -auto-orient -thumbnail "$2x$2>" -quality 80 jpg:- 2>/dev/null`},
	{"convert", []thumbKind{picture, document},
		`exec convert "$1[0]" -auto-orient -thumbnail "$2x$2>" -quality 80 jpg:- 2>/dev/null`},
	{"ffmpeg", []thumbKind{picture},
		`exec ffmpeg -nostdin -v error -i "file:$1" -frames:v 1 -vf "scale=w=$2:h=$2:force_original_aspect_ratio=decrease" -f image2pipe -c:v mjpeg -q:v 4 - 2>/dev/null`},
	{"ffmpeg", []thumbKind{film},
		`exec ffmpeg -nostdin -v error -i "file:$1" -frames:v 1 -vf "thumbnail,scale=w=$2:h=$2:force_original_aspect_ratio=decrease" -f image2pipe -c:v mjpeg -q:v 4 - 2>/dev/null`},
	{"sips", []thumbKind{picture, document},
		`t=$(mktemp -d) || exit 1; sips -s format jpeg -Z "$2" "$1" --out "$t/t.jpg" >/dev/null 2>&1 && cat "$t/t.jpg"; s=$?; rm -rf "$t"; exit $s`},
	{"pdftoppm", []thumbKind{document},
		`t=$(mktemp -d) || exit 1; pdftoppm -jpeg -f 1 -l 1 -scale-to "$2" -singlefile "$1" "$t/t" 2>/dev/null && cat "$t/t.jpg"; s=$?; rm -rf "$t"; exit $s`},
}

// ErrNoThumbnail is a file with no small picture: not a picture, or no tool and too large to send.
var ErrNoThumbnail = errors.New("no thumbnail")

// Thumbnail is a small picture of p at most pixels on its longer side, made on the host; or p
// itself (whole) when the host has no tool for it and it is small enough to send.
func (h *Host) Thumbnail(ctx context.Context, p string, pixels int) ([]byte, bool, error) {
	p = h.Expand(p)
	kind := thumbKindOf(p)
	if kind == notPicture {
		return nil, false, ErrNoThumbnail
	}
	if pixels < 16 || pixels > 2048 {
		return nil, false, fmt.Errorf("%d pixels is not a thumbnail's size", pixels)
	}
	for _, t := range thumbTools {
		if !h.has(t.tool) || !kindIn(kind, t.kinds) {
			continue
		}
		var out bytes.Buffer
		limited := &limitWriter{w: &out, left: thumbLimit}
		err := h.runIO(ctx, nil, limited, "sh -c "+quote(t.sh)+" sh "+quote(p)+" "+strconv.Itoa(pixels))
		if ctx.Err() != nil {
			return nil, false, ctx.Err()
		}
		if err == nil && out.Len() > 0 && !limited.over {
			return out.Bytes(), false, nil
		}
	}
	if kind == film || h.fs == nil {
		return nil, false, ErrNoThumbnail
	}
	st, err := h.fs.Stat(p)
	if err != nil {
		return nil, false, describe(err, p)
	}
	if st.Size() > wholeLimit {
		return nil, false, ErrNoThumbnail
	}
	f, err := h.fs.Open(p)
	if err != nil {
		return nil, false, describe(err, p)
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(&counting{ctx: ctx, r: f}, wholeLimit+1))
	if err != nil {
		return nil, false, err
	}
	return b, true, nil
}

func kindIn(k thumbKind, kinds []thumbKind) bool {
	for _, x := range kinds {
		if x == k {
			return true
		}
	}
	return false
}

// limitWriter keeps at most left bytes, noting when more came.
type limitWriter struct {
	w    io.Writer
	left int
	over bool
}

func (l *limitWriter) Write(p []byte) (int, error) {
	if len(p) > l.left {
		l.over = true
		return 0, errors.New("too large for a thumbnail")
	}
	l.left -= len(p)
	return l.w.Write(p)
}
