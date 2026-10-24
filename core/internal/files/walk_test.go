// walk_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-24
//
// Purpose: Get Info and the search (walk.go) against the test SSH server: an item's owner, group
// and change time; a folder's size counted below it, links not followed; a search below a folder
// matching case aside and a decomposed name (a Mac host's) to a composed query, hidden items only
// when asked, links found as themselves and not searched into, and its limit.

//go:build unix

package files

import (
	"context"
	"errors"
	"os"
	"os/user"
	"path/filepath"
	"sort"
	"testing"
)

func TestGetInfoCountsAFolderBelowItWithoutFollowingLinks(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		write(t, filepath.Join(home, "models", "a.bin"), "12345")
		write(t, filepath.Join(home, "models", "deep", "b.bin"), "123")
		write(t, filepath.Join(home, "models", ".cache", "c.bin"), "12")
		write(t, filepath.Join(home, "big", "huge.bin"), "1234567890")
		os.Symlink(filepath.Join(home, "big"), filepath.Join(home, "models", "big"))
		info, err := h.GetInfo("~/models")
		me, _ := user.Current()
		if err != nil || !info.Entry.Folder || info.Entry.Dir != home || info.Owner != me.Username || info.Changed == 0 {
			t.Fatalf("GetInfo = %+v %v", info, err)
		}
		var reports int
		size, items, err := h.Count(context.Background(), "~/models", func(int64, int64) { reports++ })
		// a.bin, deep, deep/b.bin, .cache, .cache/c.bin and the link: 6 items; 5 + 3 + 2 bytes, and the
		// link's own size, the length of the path it names — not huge.bin's 10.
		want := int64(10 + len(filepath.Join(home, "big")))
		if err != nil || items != 6 || size != want || reports != 3 {
			t.Fatalf("Count = %d bytes, %d items, %d reports, %v", size, items, reports, err)
		}
	})
}

func TestTheSearchFindsNamesBelowAFolder(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		write(t, filepath.Join(home, "out", "Cat_001.png"), "c")
		write(t, filepath.Join(home, "out", "night", "cat_002.png"), "c")
		write(t, filepath.Join(home, "out", ".hidden", "cat_003.png"), "c")
		write(t, filepath.Join(home, "out", ".cat_004.png"), "c")
		write(t, filepath.Join(home, "out", "Café cat.png"), "c") // decomposed, as a Mac writes it
		write(t, filepath.Join(home, "elsewhere", "cat_005.png"), "c")
		os.Symlink(filepath.Join(home, "elsewhere"), filepath.Join(home, "out", "cats-link"))
		find := func(query string, hidden bool) []string {
			var got []string
			err := h.Search(context.Background(), "~/out", query, hidden, 100, func(entries []Entry, _ int64) bool {
				for _, e := range entries {
					rel, _ := filepath.Rel(filepath.Join(home, "out"), filepath.Join(e.Dir, e.Name))
					got = append(got, rel)
				}
				return true
			})
			if err != nil {
				t.Fatal(err)
			}
			sort.Strings(got)
			return got
		}
		if got := find("CAT", false); len(got) != 4 || got[0] != "Café cat.png" || got[1] != "Cat_001.png" ||
			got[2] != "cats-link" || got[3] != "night/cat_002.png" {
			t.Fatalf("CAT: %q", got)
		}
		if got := find("café", false); len(got) != 1 {
			t.Fatalf("a composed query for a decomposed name: %q", got)
		}
		if got := find("cat_00", true); len(got) != 4 {
			t.Fatalf("with hidden items: %q", got)
		}
		var found int
		err := h.Search(context.Background(), "~/out", "cat", true, 2, func(entries []Entry, _ int64) bool {
			found += len(entries)
			return true
		})
		if !errors.Is(err, ErrLimit) || found != 2 {
			t.Fatalf("the limit: %d found, %v", found, err)
		}
	})
}
