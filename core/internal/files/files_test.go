// files_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: a host's files (files.go) against the test SSH server, with SFTP and without it (the
// commands' way), and this device's own (device.go): the user's folders; an upload landing in a folder made for it, a second of the
// same name numbered, a name that tries to leave its folder kept in it, a cancelled upload leaving
// nothing; a download whole, with its size, and refused for nothing and for a folder; printed paths
// resolved as SiliconDesk resolves them.

//go:build unix

package files

import (
	"bytes"
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/spectashell/core/internal/sshtest"
)

// both runs test with a host that serves SFTP, with one that does not, and on this device's own
// files with its shell and without commands (onDevice).
func both(t *testing.T, test func(t *testing.T, h *Host, home string)) {
	defer onDevice(t, func(t *testing.T, h *Host, home string, _ bool) { test(t, h, home) })
	for _, withSFTP := range []bool{true, false} {
		name := "sftp"
		if !withSFTP {
			name = "commands"
		}
		t.Run(name, func(t *testing.T) {
			home := t.TempDir()
			s := (&sshtest.Server{Password: "pw", Home: home, SFTP: withSFTP}).Start(t)
			conn, err := ssh.Dial("tcp", s.Addr, &ssh.ClientConfig{User: "u", Auth: []ssh.AuthMethod{ssh.Password("pw")},
				HostKeyCallback: ssh.InsecureIgnoreHostKey()})
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { conn.Close() })
			h, err := Open(conn)
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(h.Close)
			if h.SFTP() != withSFTP {
				t.Fatalf("SFTP() = %v", h.SFTP())
			}
			test(t, h, home)
		})
	}
}

func TestTheUsersFolders(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if h.Home != home || h.Downloads != filepath.Join(home, "Downloads") {
			t.Fatalf("Home %q, Downloads %q", h.Home, h.Downloads)
		}
	})
}

func TestUploadsLandWhole(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		ctx := context.Background()
		var sent int64
		got, err := h.Upload(ctx, h.Downloads, "photo.png", strings.NewReader("first"), func(n int64) { sent = n })
		if err != nil || got != filepath.Join(home, "Downloads", "photo.png") || sent != 5 {
			t.Fatalf("first: %q %v, sent %d", got, err, sent)
		}
		got, err = h.Upload(ctx, h.Downloads, "photo.png", strings.NewReader("second"), nil)
		if err != nil || got != filepath.Join(home, "Downloads", "photo 2.png") {
			t.Fatalf("second: %q %v", got, err)
		}
		if b, _ := os.ReadFile(got); string(b) != "second" {
			t.Fatalf("second holds %q", b)
		}
		// A name that tries to leave the folder stays in it.
		got, err = h.Upload(ctx, h.Downloads, "../../escape.txt", strings.NewReader("x"), nil)
		if err != nil || got != filepath.Join(home, "Downloads", "escape.txt") {
			t.Fatalf("escape: %q %v", got, err)
		}
		entries, _ := os.ReadDir(filepath.Join(home, "Downloads"))
		for _, e := range entries {
			if strings.HasSuffix(e.Name(), ".sdterm-part") {
				t.Fatalf("a temporary file was left: %s", e.Name())
			}
		}
	})
}

// endless is a reader that never ends.
type endless struct{}

func (endless) Read(p []byte) (int, error) { return len(p), nil }

func TestACancelledUploadLeavesNothing(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		ctx, cancel := context.WithCancel(context.Background())
		_, err := h.Upload(ctx, h.Downloads, "big.bin", endless{}, func(n int64) {
			if n > 1<<20 {
				cancel()
			}
		})
		if !errors.Is(err, context.Canceled) {
			t.Fatalf("err = %v", err)
		}
		entries, _ := os.ReadDir(filepath.Join(home, "Downloads"))
		if len(entries) != 0 {
			t.Fatalf("left %v", entries)
		}
	})
}

func TestDownloads(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		os.MkdirAll(filepath.Join(home, "src"), 0o755)
		body := bytes.Repeat([]byte("line of output\n"), 5000)
		os.WriteFile(filepath.Join(home, "src", "main.py"), body, 0o644)
		var got bytes.Buffer
		var done, total int64
		err := h.Download(context.Background(), filepath.Join(home, "src", "main.py"), &got,
			func(d, t int64) { done, total = d, t })
		if err != nil || !bytes.Equal(got.Bytes(), body) || done != int64(len(body)) || total != int64(len(body)) {
			t.Fatalf("err %v, %d bytes, progress %d/%d", err, got.Len(), done, total)
		}
		if err := h.Download(context.Background(), filepath.Join(home, "none"), io.Discard, func(int64, int64) {}); !errors.Is(err, ErrNotFound) {
			t.Fatalf("a missing file: %v", err)
		}
		if err := h.Download(context.Background(), filepath.Join(home, "src"), io.Discard, func(int64, int64) {}); err == nil {
			t.Fatal("a folder was downloaded")
		}
	})
}

func TestPrintedPathsAreResolvedOnTheHost(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		os.MkdirAll(filepath.Join(home, "proj", "src"), 0o755)
		os.WriteFile(filepath.Join(home, "proj", "src", "x.go"), nil, 0o644)
		os.WriteFile(filepath.Join(home, "notes.md"), nil, 0o644)
		proj := filepath.Join(home, "proj")
		got := h.Resolve(proj, []string{"src/x.go", "b/src/x.go", "~/notes.md", "numpy.ndarray", "/etc", "../notes.md"})
		want := []string{filepath.Join(proj, "src/x.go"), filepath.Join(proj, "src/x.go"), filepath.Join(home, "notes.md"),
			"", "/etc", filepath.Join(home, "notes.md")}
		for i := range want {
			if got[i] != want[i] {
				t.Errorf("%d: %q, want %q", i, got[i], want[i])
			}
		}
		// Without a folder, a relative path names nothing.
		if got := h.Resolve("", []string{"src/x.go"}); got[0] != "" {
			t.Fatalf("no folder: %q", got[0])
		}
	})
}

func TestNumberedNames(t *testing.T) {
	for _, c := range []struct {
		name string
		n    int
		want string
	}{{"photo.png", 1, "photo.png"}, {"photo.png", 2, "photo 2.png"}, {".bashrc", 3, ".bashrc 3"}, {"Makefile", 2, "Makefile 2"}} {
		if got := numbered(c.name, c.n); got != c.want {
			t.Errorf("numbered(%q, %d) = %q, want %q", c.name, c.n, got, c.want)
		}
	}
	for in, want := range map[string]string{"a/b.txt": "b.txt", "..": "file", "": "file", "/": "file"} {
		if got := cleanName(in); got != want {
			t.Errorf("cleanName(%q) = %q, want %q", in, got, want)
		}
	}
}
