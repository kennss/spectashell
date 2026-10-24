// trash_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-24
//
// Purpose: the Trash (trash.go) against the test SSH server, as a Linux host and as this machine:
// the Trash's folder listed with where each item came from and when (Linux's records), Put Back
// from the records with the item's folder made again and its record gone, a name taken there
// asked about, Put Back to an exact place (an undo, a Mac's Trash), Delete Immediately refusing
// what is not in the Trash, and Empty Trash.

//go:build unix

package files

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestTheTrashListsWhereItsItemsCameFromAndPutsThemBack(t *testing.T) {
	hosts(t, func(t *testing.T, h *Host, home string, linux bool) {
		ctx := context.Background()
		write(t, filepath.Join(home, "out", "night", "frame 1.png"), "1")
		write(t, filepath.Join(home, "out", "frame 2.png"), "2")
		before := time.Now().Add(-2 * time.Second).Unix()
		went, err := h.Trash(ctx, []string{"~/out/night/frame 1.png", "~/out/frame 2.png"})
		if err != nil || len(went) != 2 {
			t.Fatalf("Trash = %+v %v", went, err)
		}
		files, records, err := h.TrashFolder()
		if err != nil || files != trashFiles(home, linux) || records != linux {
			t.Fatalf("TrashFolder = %q %v %v", files, records, err)
		}
		listing, err := h.List(files, 0)
		if err != nil || !listing.Trash || len(listing.Entries) != 2 {
			t.Fatalf("the Trash listed: %+v %v", listing, err)
		}
		for _, e := range listing.Entries {
			if !linux {
				if e.TrashedFrom != "" || e.TrashedAt != 0 {
					t.Fatalf("a Mac's Trash recorded %+v", e)
				}
				continue
			}
			want := filepath.Join(home, "out", "night", "frame 1.png")
			if e.Name == "frame 2.png" {
				want = filepath.Join(home, "out", "frame 2.png")
			}
			if e.TrashedFrom != want || e.TrashedAt < before || e.TrashedAt > time.Now().Unix()+2 {
				t.Fatalf("%s: from %q at %d", e.Name, e.TrashedFrom, e.TrashedAt)
			}
		}
		if !linux {
			// A Mac's Trash keeps no record: Put Back needs the place, which an undo has.
			if _, err := h.PutBack(ctx, []string{went[0].To}, nil, Ask, nil); err == nil ||
				!strings.Contains(err.Error(), "no record") {
				t.Fatalf("Put Back without a record: %v", err)
			}
			back, err := h.PutBack(ctx, []string{went[0].To}, []string{went[0].From}, KeepBoth, nil)
			if err != nil || back[0].To != went[0].From || read(t, went[0].From) != "1" {
				t.Fatalf("Put Back to its place: %+v %v", back, err)
			}
			return
		}
		// Put Back makes the folder again, and the record goes.
		os.RemoveAll(filepath.Join(home, "out", "night"))
		write(t, filepath.Join(home, "out", "frame 2.png"), "a new one")
		var asked Taken
		ask := func(_ context.Context, t Taken) (Choice, bool, error) { asked = t; return ChooseKeepBoth, false, nil }
		back, err := h.PutBack(ctx, []string{went[0].To, went[1].To}, nil, Ask, ask)
		if err != nil || len(back) != 2 || back[0].To != went[0].From ||
			back[1].To != filepath.Join(home, "out", "frame 2 2.png") || asked.Existing.Name != "frame 2.png" {
			t.Fatalf("Put Back = %+v %v (asked %+v)", back, err, asked)
		}
		if read(t, back[1].To) != "2" || read(t, filepath.Join(home, "out", "frame 2.png")) != "a new one" {
			t.Fatal("Put Back replaced the new frame 2")
		}
		if infos, _ := os.ReadDir(filepath.Join(home, ".local", "share", "Trash", "info")); len(infos) != 0 {
			t.Fatalf("records left: %v", infos)
		}
	})
}

func TestDeleteImmediatelyAndEmptyTrashDeleteOnlyTheTrash(t *testing.T) {
	hosts(t, func(t *testing.T, h *Host, home string, linux bool) {
		ctx := context.Background()
		write(t, filepath.Join(home, "a.png"), "a")
		write(t, filepath.Join(home, "set", "b.png"), "b")
		write(t, filepath.Join(home, "keep.png"), "k")
		went, err := h.Trash(ctx, []string{"~/a.png", "~/set"})
		if err != nil {
			t.Fatal(err)
		}
		if _, err := h.Delete(ctx, []string{"~/keep.png"}); err == nil || !strings.Contains(err.Error(), "not in the Trash") {
			t.Fatalf("Delete outside the Trash: %v", err)
		}
		if read(t, filepath.Join(home, "keep.png")) != "k" {
			t.Fatal("Delete deleted a file outside the Trash")
		}
		if gone, err := h.Delete(ctx, []string{went[0].To}); err != nil || len(gone) != 1 || gone[0].To != "" {
			t.Fatalf("Delete = %+v %v", gone, err)
		}
		if _, err := os.Stat(went[0].To); !os.IsNotExist(err) {
			t.Fatal("the deleted item is still there")
		}
		if err := h.EmptyTrash(ctx); err != nil {
			t.Fatal(err)
		}
		files := trashFiles(home, linux)
		if infos, _ := os.ReadDir(files); len(infos) != 0 {
			t.Fatalf("the emptied Trash holds %v", infos)
		}
		if linux {
			if infos, _ := os.ReadDir(filepath.Join(home, ".local", "share", "Trash", "info")); len(infos) != 0 {
				t.Fatalf("records left: %v", infos)
			}
		}
		if read(t, filepath.Join(home, "keep.png")) != "k" {
			t.Fatal("Empty Trash deleted a file outside the Trash")
		}
	})
}

func TestAReplacedItemComesBackWhenItsReplacementFails(t *testing.T) {
	hosts(t, func(t *testing.T, h *Host, home string, linux bool) {
		write(t, filepath.Join(home, "big", "one"), "x")
		write(t, filepath.Join(home, "copies", "big", "old"), "old")
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		if _, err := h.Place(ctx, []string{"~/big"}, "~/copies", Copying, Replace, nil); err == nil {
			t.Fatal("a stopped copy succeeded")
		}
		if read(t, filepath.Join(home, "copies", "big", "old")) != "old" {
			t.Fatal("the replaced folder was not put back")
		}
	})
}
