// read_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-24
//
// Purpose: reading part of a host's file (read.go) against the test SSH server: a file whole, a
// log's end by a negative offset, a limit, what a file grew by from a known size, a file that got
// shorter, and text told from binary — a character cut at either end of a part still text.

//go:build unix

package files

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestAFileIsReadWholeFromItsEndAndAsItGrows(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			if _, err := h.Read("~/x", 0, 0); err != ErrNoSFTP {
				t.Fatalf("without SFTP: %v", err)
			}
			return
		}
		log := filepath.Join(home, "app.log")
		write(t, log, "line 1\nline 2\nline 3\n")
		whole, err := h.Read("~/app.log", 0, 0)
		if err != nil || string(whole.Data) != "line 1\nline 2\nline 3\n" || whole.Offset != 0 || whole.Size != 21 ||
			!whole.Text || whole.Modified == 0 {
			t.Fatalf("whole = %+v %v", whole, err)
		}
		end, err := h.Read("~/app.log", -7, 7)
		if err != nil || string(end.Data) != "line 3\n" || end.Offset != 14 {
			t.Fatalf("the end = %q at %d, %v", end.Data, end.Offset, err)
		}
		limited, _ := h.Read("~/app.log", 0, 4)
		if string(limited.Data) != "line" {
			t.Fatalf("limited = %q", limited.Data)
		}
		// Followed: what it grew by, from the size seen.
		f, _ := os.OpenFile(log, os.O_APPEND|os.O_WRONLY, 0)
		f.WriteString("line 4\n")
		f.Close()
		grew, _ := h.Read("~/app.log", whole.Size, 0)
		if string(grew.Data) != "line 4\n" || grew.Size != 28 {
			t.Fatalf("grew = %q, size %d", grew.Data, grew.Size)
		}
		// Rotated: shorter than the offset asked for, nothing past its end, and its size says so.
		write(t, log, "new\n")
		rotated, _ := h.Read("~/app.log", grew.Size, 0)
		if len(rotated.Data) != 0 || rotated.Size != 4 || rotated.Offset != 4 {
			t.Fatalf("rotated = %+v", rotated)
		}
		if _, err := h.Read("~/gone.log", 0, 0); err == nil || !strings.Contains(err.Error(), "is gone") {
			t.Fatalf("a file that is not there: %v", err)
		}
		if _, err := h.Read("~", 0, 0); err == nil {
			t.Fatal("a folder was read")
		}
	})
}

func TestTextIsToldFromBinary(t *testing.T) {
	for _, c := range []struct {
		name string
		data string
		text bool
	}{
		{"plain", "echo hi\n", true},
		{"korean", "로그 한 줄\n", true},
		{"cut at the start", "\xa1\x9c 줄\n", true}, // the end of "로", cut off
		{"cut at the end", "줄 \xeb\xa1", true},     // the start of "로", cut off
		{"a NUL", "ELF\x00\x01", false},
		{"not UTF-8", "caf\xe9 au lait", false},
		{"empty", "", true},
	} {
		if got := LooksLikeText([]byte(c.data)); got != c.text {
			t.Errorf("%s: text %v", c.name, got)
		}
	}
}
