// write_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-24
//
// Purpose: saving a text file from the viewer (write.go) against the test SSH server: the new
// contents in place of the old, the file's mode kept and nothing left beside it; a file changed
// since it was read — another size, or the same size and time with other bytes — not written
// unless forced; a link saved through to its target, staying a link.

//go:build unix

package files

import (
	"bytes"
	"crypto/sha256"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func digest(data []byte) []byte {
	sum := sha256.Sum256(data)
	return sum[:]
}

func TestASavedFileIsReplacedWholeKeepingItsMode(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		p := filepath.Join(home, "conf", "app.yaml")
		write(t, p, "port: 80\n")
		os.Chmod(p, 0o640)
		part, err := h.Read(p, 0, 0)
		if err != nil {
			t.Fatal(err)
		}
		saved, err := h.Write("~/conf/app.yaml", []byte("port: 8080\n"), part.Size, part.Modified, digest(part.Data), false)
		if err != nil || saved.Changed || saved.Size != 11 || !bytes.Equal(saved.Digest, digest([]byte("port: 8080\n"))) {
			t.Fatalf("Write = %+v %v", saved, err)
		}
		if read(t, p) != "port: 8080\n" {
			t.Fatalf("the file holds %q", read(t, p))
		}
		if st, _ := os.Stat(p); st.Mode().Perm() != 0o640 {
			t.Fatalf("mode %o", st.Mode().Perm())
		}
		if entries, _ := os.ReadDir(filepath.Dir(p)); len(entries) != 1 {
			t.Fatalf("left beside it: %v", entries)
		}
	})
}

func TestAFileChangedSinceItWasReadIsNotWrittenUnlessForced(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		p := filepath.Join(home, "run.sh")
		write(t, p, "echo one\n")
		part, err := h.Read(p, 0, 0)
		if err != nil {
			t.Fatal(err)
		}
		// Changed within the same second, to the same size: only the bytes tell.
		os.WriteFile(p, []byte("echo two\n"), 0o644)
		st, _ := os.Stat(p)
		os.Chtimes(p, st.ModTime(), timeOf(part.Modified))
		saved, err := h.Write(p, []byte("echo mine\n"), part.Size, part.Modified, digest(part.Data), false)
		if err != nil || !saved.Changed {
			t.Fatalf("Write = %+v %v", saved, err)
		}
		if read(t, p) != "echo two\n" {
			t.Fatal("a file changed since it was read was written")
		}
		// Another size says so without reading.
		os.WriteFile(p, []byte("echo three\n"), 0o644)
		if saved, _ := h.Write(p, []byte("echo mine\n"), part.Size, part.Modified, digest(part.Data), false); !saved.Changed ||
			saved.Size != int64(len("echo three\n")) {
			t.Fatalf("another size: %+v", saved)
		}
		saved, err = h.Write(p, []byte("echo mine\n"), part.Size, part.Modified, digest(part.Data), true)
		if err != nil || saved.Changed || read(t, p) != "echo mine\n" {
			t.Fatalf("forced: %+v %v", saved, err)
		}
	})
}

func TestALinkIsSavedThroughToItsTarget(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		target := filepath.Join(home, "real", "nginx.conf")
		write(t, target, "a\n")
		link := filepath.Join(home, "nginx.conf")
		os.Symlink(target, link)
		part, _ := h.Read(link, 0, 0)
		if _, err := h.Write(link, []byte("b\n"), part.Size, part.Modified, digest(part.Data), false); err != nil {
			t.Fatal(err)
		}
		if read(t, target) != "b\n" {
			t.Fatal("the target was not written")
		}
		if st, err := os.Lstat(link); err != nil || st.Mode()&os.ModeSymlink == 0 {
			t.Fatal("the link is no longer a link")
		}
	})
}

// timeOf is Unix seconds as a time.
func timeOf(unix int64) time.Time { return time.Unix(unix, 0) }
