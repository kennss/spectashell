// thumbs_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-25
//
// Purpose: thumbnails (thumbs.go) against the test SSH server: a picture sent whole when the host
// has no tool, a film or a text file given none, and on a Mac host a JPEG made by sips.

//go:build unix

package files

import (
	"bytes"
	"context"
	"errors"
	"image"
	"image/color"
	_ "image/jpeg" // image.Decode reads what sips made
	"image/png"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestAThumbnailIsTheFileWhenTheHostHasNoTool(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		write(t, filepath.Join(home, "a.png"), "not really a png")
		write(t, filepath.Join(home, "a.txt"), "text")
		write(t, filepath.Join(home, "a.mp4"), "film")
		onlyTool(h, "")
		data, whole, err := h.Thumbnail(context.Background(), "~/a.png", 256)
		if err != nil || !whole || string(data) != "not really a png" {
			t.Fatalf("Thumbnail = %q %v %v", data, whole, err)
		}
		for _, name := range []string{"~/a.txt", "~/a.mp4"} {
			if _, _, err := h.Thumbnail(context.Background(), name, 256); !errors.Is(err, ErrNoThumbnail) {
				t.Fatalf("%s: %v", name, err)
			}
		}
	})
}

func TestAThumbnailIsMadeOnAMacHostWithSips(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("sips is a Mac's")
	}
	both(t, func(t *testing.T, h *Host, home string) {
		picture := image.NewRGBA(image.Rect(0, 0, 400, 200))
		for x := range 400 {
			picture.Set(x, x%200, color.RGBA{R: 200, A: 255})
		}
		var b bytes.Buffer
		if err := png.Encode(&b, picture); err != nil {
			t.Fatal(err)
		}
		os.WriteFile(filepath.Join(home, "a.png"), b.Bytes(), 0o644)
		onlyTool(h, "sips")
		data, whole, err := h.Thumbnail(context.Background(), "~/a.png", 64)
		if h.sh == nil {
			// No command runs: the picture itself, for the device to scale.
			if err != nil || !whole || !bytes.Equal(data, b.Bytes()) {
				t.Fatalf("without commands: whole %v, %v", whole, err)
			}
			return
		}
		if err != nil || whole {
			t.Fatalf("Thumbnail: whole %v, %v", whole, err)
		}
		made, format, err := image.Decode(bytes.NewReader(data))
		if err != nil {
			t.Fatalf("the thumbnail cannot be read: %v", err)
		}
		if format != "jpeg" || made.Bounds().Dx() != 64 || made.Bounds().Dy() != 32 {
			t.Fatalf("made a %s of %v", format, made.Bounds())
		}
	})
}
