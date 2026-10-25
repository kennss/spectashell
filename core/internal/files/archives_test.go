// archives_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-25
//
// Purpose: Compress and Extract (archives.go) against the test SSH server, with each tool this
// machine has made the only one: a zip made beside its items (a name taken numbered, a name read
// as an option kept a name) and taken apart again, one item as itself and several in a folder
// named after the archive; a tar.gz; an archive whose links point outside it, those links left
// out; a stopped extraction leaving nothing; a host with no tool told so. Without commands (the
// iPad's own files) Go does both, and a tar compressed as Go cannot read is refused.

//go:build unix

package files

import (
	"archive/zip"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// onlyTool makes tools the host's only ones (none when none are named), as the test asks.
func onlyTool(h *Host, tools ...string) {
	h.mu.Lock()
	h.tools = map[string]bool{}
	for _, t := range tools {
		if t != "" {
			h.tools[t] = true
		}
	}
	h.mu.Unlock()
}

func TestAZipIsMadeAndTakenApartWithEachTool(t *testing.T) {
	for _, tools := range [][2]string{{"zip", "unzip"}, {"bsdtar", "bsdtar"}, {"python3", "python3"}} {
		if _, err := exec.LookPath(tools[0]); err != nil && tools[0] != "bsdtar" {
			t.Logf("no %s here", tools[0])
			continue
		}
		if tools[0] == "bsdtar" {
			if out, _ := exec.Command("tar", "--version").Output(); !strings.Contains(string(out), "bsdtar") {
				t.Log("no bsdtar here")
				continue
			}
		}
		t.Run(tools[0], func(t *testing.T) {
			both(t, func(t *testing.T, h *Host, home string) {
				if !h.SFTP() {
					return // Extract checks what it made over SFTP
				}
				ctx := context.Background()
				write(t, filepath.Join(home, "out", "-x.png"), "x")
				write(t, filepath.Join(home, "out", "set", "b.png"), "b")
				write(t, filepath.Join(home, "out", "Archive.zip"), "taken")
				onlyTool(h, tools[0], tools[1])
				made, err := h.Compress(ctx, []string{"~/out/-x.png", "~/out/set"}, "Archive")
				if err != nil || made.To != filepath.Join(home, "out", "Archive 2.zip") {
					t.Fatalf("Compress = %+v %v", made, err)
				}
				z, err := zip.OpenReader(made.To)
				if err != nil {
					t.Fatal(err)
				}
				var names []string
				for _, f := range z.File {
					names = append(names, strings.TrimSuffix(f.Name, "/"))
				}
				z.Close()
				if got := strings.Join(names, " "); !strings.Contains(got, "-x.png") || !strings.Contains(got, "set/b.png") ||
					strings.Contains(got, "./") {
					t.Fatalf("the zip holds %q", got)
				}
				out, outside, err := h.Extract(ctx, made.To)
				if err != nil || outside != 0 || out.To != filepath.Join(home, "out", "Archive 2") || out.From != made.To {
					t.Fatalf("Extract = %+v %d %v", out, outside, err)
				}
				if read(t, filepath.Join(out.To, "set", "b.png")) != "b" || read(t, filepath.Join(out.To, "-x.png")) != "x" {
					t.Fatal("the archive came apart wrong")
				}
				// One item gives that item, beside its original: "set 2".
				one, err := h.Compress(ctx, []string{"~/out/set"}, "set")
				if err != nil {
					t.Fatal(err)
				}
				out, _, err = h.Extract(ctx, one.To)
				if err != nil || out.To != filepath.Join(home, "out", "set 2") || read(t, filepath.Join(out.To, "b.png")) != "b" {
					t.Fatalf("one item: %+v %v", out, err)
				}
				if leftovers, _ := filepath.Glob(filepath.Join(home, "out", ".*")); len(leftovers) != 0 {
					t.Fatalf("left behind: %v", leftovers)
				}
			})
		})
	}
}

func TestATarIsTakenApartAndLinksOutsideItAreLeftOut(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		src := t.TempDir()
		write(t, filepath.Join(src, "photos", "a.png"), "a")
		os.Symlink("/etc/hosts", filepath.Join(src, "photos", "hosts"))
		os.Symlink("a.png", filepath.Join(src, "photos", "same"))
		archive := filepath.Join(home, "photos.tar.gz")
		if out, err := exec.Command("tar", "-czf", archive, "-C", src, "photos").CombinedOutput(); err != nil {
			t.Fatalf("tar: %v %s", err, out)
		}
		out, outside, err := h.Extract(context.Background(), "~/photos.tar.gz")
		if err != nil || outside != 1 || out.To != filepath.Join(home, "photos") {
			t.Fatalf("Extract = %+v %d %v", out, outside, err)
		}
		if _, err := os.Lstat(filepath.Join(out.To, "hosts")); !os.IsNotExist(err) {
			t.Fatal("a link outside the archive was kept")
		}
		if target, err := os.Readlink(filepath.Join(out.To, "same")); err != nil || target != "a.png" {
			t.Fatalf("a link inside it: %q %v", target, err)
		}
	})
}

func TestAStoppedExtractionLeavesNothingAndAHostWithoutToolsIsTold(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		write(t, filepath.Join(home, "set", "b.png"), "b")
		made, err := h.Compress(context.Background(), []string{"~/set"}, "set")
		if err != nil {
			t.Fatal(err)
		}
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		if _, _, err := h.Extract(ctx, made.To); err == nil {
			t.Fatal("a stopped extraction succeeded")
		}
		if entries, _ := os.ReadDir(home); len(entries) != 2 {
			t.Fatalf("the home holds %v", entries)
		}
		if h.sh == nil {
			// Without commands, Go makes and opens zips and tars itself, and says what it cannot open.
			write(t, filepath.Join(home, "set.tar.xz"), "xz")
			if _, _, err := h.Extract(context.Background(), "~/set.tar.xz"); err == nil ||
				!strings.Contains(err.Error(), "cannot open") {
				t.Fatalf("an xz tar without commands: %v", err)
			}
			return
		}
		onlyTool(h, "")
		if _, err := h.Compress(context.Background(), []string{"~/set"}, "again"); err == nil ||
			!strings.Contains(err.Error(), "no zip") {
			t.Fatalf("no tool to compress with: %v", err)
		}
		if _, _, err := h.Extract(context.Background(), made.To); err == nil || !strings.Contains(err.Error(), "no unzip") {
			t.Fatalf("no tool to extract with: %v", err)
		}
		if _, _, err := h.Extract(context.Background(), "~/set/b.png"); err == nil || !strings.Contains(err.Error(), "not an archive") {
			t.Fatalf("not an archive: %v", err)
		}
	})
}
