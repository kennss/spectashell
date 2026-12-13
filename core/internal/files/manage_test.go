// manage_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-12-13
//
// Purpose: the file manager's work (manage.go) against the test SSH server: a folder listed with
// its entries, its links and their targets, and not again while unchanged, or refused without
// SFTP; a new folder and a rename refused over a taken name; Move to Trash into the user's Trash
// with its info file (the freedesktop.org one; a Mac's own ~/.Trash), a taken name there numbered;
// copies and moves keeping both by default, a folder never into itself, a move within one disk a
// rename; each answer to a name taken (Replace into the Trash, Keep Both, Skip, Stop, for all);
// the Finder's drop, moving within a disk and copying from another; exact places for an undo.
//
// Notes:
// - A host here is this machine. `hosts` runs a test on it as a Linux host too, with a stand-in
//   `uname` first on the commands' PATH, so the freedesktop.org Trash is tested on a Mac; and a
//   stand-in `stat` puts the folder named by SDTERM_TEST_OTHER_DISK on a disk of its own. It runs
//   on this device's own files too, with the Mac's shell and without commands (onDevice).

//go:build unix

package files

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/kennss/spectashell/core/internal/sshtest"
	"golang.org/x/crypto/ssh"
)

// fakeUname says the host is Linux; fakeStat puts $SDTERM_TEST_OTHER_DISK on a disk of its own
// for the `device` function (stat -c %d, then stat -f %d).
const (
	fakeUname = "#!/bin/sh\n[ \"$1\" = -s ] && { echo Linux; exit 0; }\nexec /usr/bin/uname \"$@\"\n"
	fakeStat  = `#!/bin/sh
if { [ "$1" = -c ] || [ "$1" = -f ]; } && [ "$2" = %d ] && [ -n "$SDTERM_TEST_OTHER_DISK" ]; then
  case "$4" in "$SDTERM_TEST_OTHER_DISK"|"$SDTERM_TEST_OTHER_DISK"/*) echo 4242; exit 0;; esac
fi
exec /usr/bin/stat "$@"
`
)

// hosts runs test on an SFTP host that is this machine and, unless this is Linux, on one that
// says it is Linux; linux says which. otherDisk is a folder in home on a disk of its own.
func hosts(t *testing.T, test func(t *testing.T, h *Host, home string, linux bool)) {
	systems := []bool{runtime.GOOS == "linux"}
	if runtime.GOOS != "linux" {
		systems = append(systems, true)
	}
	for _, linux := range systems {
		name := runtime.GOOS
		if linux {
			name = "linux"
		}
		t.Run(name, func(t *testing.T) {
			home := t.TempDir()
			bin := t.TempDir()
			if err := os.WriteFile(filepath.Join(bin, "stat"), []byte(fakeStat), 0o755); err != nil {
				t.Fatal(err)
			}
			if linux && runtime.GOOS != "linux" {
				if err := os.WriteFile(filepath.Join(bin, "uname"), []byte(fakeUname), 0o755); err != nil {
					t.Fatal(err)
				}
			}
			env := []string{"PATH=" + bin + ":/usr/bin:/bin", "SDTERM_TEST_OTHER_DISK=" + filepath.Join(home, "otherdisk")}
			s := (&sshtest.Server{Password: "pw", Home: home, SFTP: true, Env: env}).Start(t)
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
			test(t, h, home, linux)
		})
	}
	bin := t.TempDir()
	if err := os.WriteFile(filepath.Join(bin, "stat"), []byte(fakeStat), 0o755); err != nil {
		t.Fatal(err)
	}
	onDevice(t, func(t *testing.T, h *Host, home string, linux bool) {
		t.Setenv("SDTERM_TEST_OTHER_DISK", filepath.Join(home, "otherdisk"))
		test(t, h, home, linux)
	}, "PATH="+bin+":/usr/bin:/bin")
}

// trashFiles is where the test host's Trash keeps its items.
func trashFiles(home string, linux bool) string {
	if linux {
		return filepath.Join(home, ".local", "share", "Trash", "files")
	}
	return filepath.Join(home, ".Trash")
}

func read(t *testing.T, p string) string {
	t.Helper()
	b, err := os.ReadFile(p)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// tos is each change's To.
func tos(changes []Change) []string {
	out := make([]string, len(changes))
	for i, c := range changes {
		out[i] = c.To
	}
	return out
}

func write(t *testing.T, p, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(text), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestAFolderIsListedWithItsLinksAndNotAgainWhileUnchanged(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		out := filepath.Join(home, "outputs")
		write(t, filepath.Join(out, "a.png"), "12345")
		os.Mkdir(filepath.Join(out, "night"), 0o755)
		os.Symlink(filepath.Join(out, "night"), filepath.Join(out, "latest"))
		os.Symlink(filepath.Join(out, "gone"), filepath.Join(out, "broken"))
		listing, err := h.List("~/outputs", 0)
		if !h.SFTP() {
			if err != ErrNoSFTP {
				t.Fatalf("without SFTP: %v", err)
			}
			return
		}
		if err != nil || listing.Dir != out || listing.Unchanged || listing.Modified == 0 || listing.Trash {
			t.Fatalf("List = %+v %v", listing, err)
		}
		byName := map[string]Entry{}
		for _, e := range listing.Entries {
			byName[e.Name] = e
		}
		if e := byName["a.png"]; e.Folder || e.Size != 5 || e.Mode != 0o644 {
			t.Fatalf("a.png = %+v", e)
		}
		if e := byName["night"]; !e.Folder || e.Link {
			t.Fatalf("night = %+v", e)
		}
		if e := byName["latest"]; !e.Folder || !e.Link || e.Broken || e.LinkTarget != filepath.Join(out, "night") {
			t.Fatalf("latest = %+v", e)
		}
		if e := byName["broken"]; !e.Link || !e.Broken {
			t.Fatalf("broken = %+v", e)
		}
		if again, err := h.List(out, listing.Modified); err != nil || !again.Unchanged || len(again.Entries) != 0 {
			t.Fatalf("asked again: %+v, %v", again, err)
		}
		if _, err := h.List("~/nothing", 0); err == nil || !strings.Contains(err.Error(), "is gone") {
			t.Fatalf("a folder that is not there: %v", err)
		}
	})
}

func TestANewFolderAndARenameNeverTakeAName(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		made, err := h.NewFolder("~", "sorted")
		if err != nil || made != filepath.Join(home, "sorted") {
			t.Fatalf("NewFolder = %q %v", made, err)
		}
		if _, err := h.NewFolder(home, "sorted"); err == nil {
			t.Fatal("a second folder of the same name was made")
		}
		write(t, filepath.Join(home, "a.txt"), "a")
		write(t, filepath.Join(home, "b.txt"), "b")
		if _, err := h.Rename(filepath.Join(home, "a.txt"), "b.txt"); err == nil {
			t.Fatal("a rename replaced b.txt")
		}
		renamed, err := h.Rename(filepath.Join(home, "a.txt"), "../escaped.txt")
		if err != nil || renamed != filepath.Join(home, "escaped.txt") {
			t.Fatalf("a name that tries to leave its folder: %q %v", renamed, err)
		}
	})
}

func TestMoveToTrashUsesTheUsersTrash(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		write(t, filepath.Join(home, "out", "frame.png"), "png")
		write(t, filepath.Join(home, "other", "frame.png"), "second")
		went, err := h.Trash(context.Background(), []string{"~/out/frame.png", filepath.Join(home, "other", "frame.png")})
		if err != nil || len(went) != 2 {
			t.Fatalf("Trash = %v %v", went, err)
		}
		// The freedesktop.org Trash but on a Mac with commands, whose Trash is the Finder's.
		linux := runtime.GOOS != "darwin" || h.sh == nil
		files := trashFiles(home, linux)
		if went[0].To != filepath.Join(files, "frame.png") || went[1].To != filepath.Join(files, "frame.png 2") ||
			went[0].From != filepath.Join(home, "out", "frame.png") || !went[0].Moved {
			t.Fatalf("went %+v", went)
		}
		if b, _ := os.ReadFile(went[1].To); string(b) != "second" {
			t.Fatalf("the second holds %q", b)
		}
		if linux {
			info, _ := os.ReadFile(filepath.Join(home, ".local", "share", "Trash", "info", "frame.png.trashinfo"))
			if !strings.HasPrefix(string(info), "[Trash Info]\nPath="+filepath.Join(home, "out", "frame.png")+
				"\nDeletionDate=") {
				t.Fatalf("its info:\n%s", info)
			}
		}
		if _, err := os.Stat(filepath.Join(home, "out", "frame.png")); !os.IsNotExist(err) {
			t.Fatal("the original is still there")
		}
		if _, err := h.Trash(context.Background(), []string{"~"}); err == nil {
			t.Fatal("the home went to the Trash")
		}
	})
}

func TestCopiesAndMovesKeepBothByDefault(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		ctx := context.Background()
		write(t, filepath.Join(home, "out", "a.png"), "new")
		write(t, filepath.Join(home, "out", "set", "b.png"), "b")
		write(t, filepath.Join(home, "keep", "a.png"), "old")
		made, err := h.Place(ctx, []string{"~/out/a.png", "~/out/set"}, "~/keep", Copying, KeepBoth, nil)
		if err != nil || len(made) != 2 || made[0].To != filepath.Join(home, "keep", "a 2.png") ||
			made[1].To != filepath.Join(home, "keep", "set") || made[0].Moved || made[0].From != filepath.Join(home, "out", "a.png") {
			t.Fatalf("Copy = %+v %v", made, err)
		}
		if read(t, filepath.Join(home, "keep", "a.png")) != "old" {
			t.Fatal("the copy replaced a.png")
		}
		if read(t, filepath.Join(home, "keep", "set", "b.png")) != "b" {
			t.Fatal("the folder was not copied whole")
		}
		// A copy into its own folder is a duplicate: "a 2.png", even when told to ask.
		asked := false
		ask := func(context.Context, Taken) (Choice, bool, error) { asked = true; return ChooseStop, false, nil }
		if made, err := h.Place(ctx, []string{"~/out/a.png"}, "~/out", Copying, Ask, ask); err != nil || asked ||
			made[0].To != filepath.Join(home, "out", "a 2.png") {
			t.Fatalf("a duplicate: %+v %v (asked %v)", made, err, asked)
		}
		// A move within one disk is a rename, and keeps both too.
		made, err = h.Place(ctx, []string{"~/out/a.png"}, "~/keep", Moving, KeepBoth, nil)
		if err != nil || made[0].To != filepath.Join(home, "keep", "a 3.png") || !made[0].Moved {
			t.Fatalf("Move = %+v %v", made, err)
		}
		if _, err := os.Stat(filepath.Join(home, "out", "a.png")); !os.IsNotExist(err) {
			t.Fatal("the moved file is still where it was")
		}
		// A folder never goes into itself.
		if _, err := h.Place(ctx, []string{"~/keep"}, "~/keep/set", Moving, KeepBoth, nil); err == nil ||
			!strings.Contains(err.Error(), "into itself") {
			t.Fatalf("a folder into itself: %v", err)
		}
	})
}

func TestANameTakenIsAskedAboutAndAnsweredForTheRest(t *testing.T) {
	hosts(t, func(t *testing.T, h *Host, home string, linux bool) {
		ctx := context.Background()
		for _, n := range []string{"1", "2", "3", "4"} {
			write(t, filepath.Join(home, "new", n+".png"), "new "+n)
			write(t, filepath.Join(home, "old", n+".png"), "old "+n)
		}
		var asked []Taken
		answers := []struct {
			c   Choice
			all bool
		}{{ChooseReplace, false}, {ChooseSkip, false}, {ChooseKeepBoth, true}}
		ask := func(_ context.Context, t Taken) (Choice, bool, error) {
			asked = append(asked, t)
			a := answers[len(asked)-1]
			return a.c, a.all, nil
		}
		var paths []string
		for _, n := range []string{"1", "2", "3", "4"} {
			paths = append(paths, "~/new/"+n+".png")
		}
		made, err := h.Place(ctx, paths, "~/old", Copying, Ask, ask)
		if err != nil || len(asked) != 3 {
			t.Fatalf("Place = %+v %v, asked %d times", made, err, len(asked))
		}
		first := asked[0]
		if first.Incoming.Name != "1.png" || first.Incoming.Dir != filepath.Join(home, "new") || first.Existing.Size != 5 ||
			first.Folder != filepath.Join(home, "old") || first.Remaining != 3 {
			t.Fatalf("the first question: %+v", first)
		}
		// 1 replaced (the old one in the Trash), 2 skipped, 3 and 4 kept both, the last without asking.
		want := []string{filepath.Join(home, "old", "1.png"), filepath.Join(home, "old", "3 2.png"), filepath.Join(home, "old", "4 2.png")}
		if got := tos(made); strings.Join(got, "|") != strings.Join(want, "|") {
			t.Fatalf("made %v", got)
		}
		if made[0].Replaced != filepath.Join(trashFiles(home, linux), "1.png") || read(t, made[0].Replaced) != "old 1" {
			t.Fatalf("the replaced item went to %q", made[0].Replaced)
		}
		if read(t, filepath.Join(home, "old", "1.png")) != "new 1" || read(t, filepath.Join(home, "old", "2.png")) != "old 2" {
			t.Fatal("Replace or Skip did not")
		}
		// Stop ends the change; what was done stays done.
		write(t, filepath.Join(home, "new", "5.png"), "new 5")
		stop := func(context.Context, Taken) (Choice, bool, error) { return ChooseStop, false, nil }
		made, err = h.Place(ctx, []string{"~/new/5.png", "~/new/1.png"}, "~/old", Moving, Ask, stop)
		if !errors.Is(err, ErrStopped) || len(made) != 1 || made[0].To != filepath.Join(home, "old", "5.png") {
			t.Fatalf("stopped: %+v %v", made, err)
		}
		if _, err := os.Stat(filepath.Join(home, "new", "1.png")); err != nil {
			t.Fatal("the item stopped at moved")
		}
		// A folder is never replaced by an item inside it.
		write(t, filepath.Join(home, "box", "box", "x"), "x")
		if _, err := h.Place(ctx, []string{"~/box/box"}, "~", Moving, Replace, nil); err == nil ||
			!strings.Contains(err.Error(), "inside it") {
			t.Fatalf("a folder replaced by what it holds: %v", err)
		}
	})
}

func TestADropMovesWithinADiskAndCopiesFromAnother(t *testing.T) {
	hosts(t, func(t *testing.T, h *Host, home string, linux bool) {
		ctx := context.Background()
		write(t, filepath.Join(home, "here", "a.png"), "a")
		write(t, filepath.Join(home, "otherdisk", "b.png"), "b")
		os.Mkdir(filepath.Join(home, "to"), 0o755)
		made, err := h.Place(ctx, []string{"~/here/a.png", "~/otherdisk/b.png"}, "~/to", Placing, Ask, nil)
		if err != nil || len(made) != 2 || !made[0].Moved || made[1].Moved {
			t.Fatalf("Place = %+v %v", made, err)
		}
		if _, err := os.Stat(filepath.Join(home, "here", "a.png")); !os.IsNotExist(err) {
			t.Fatal("a.png was copied, not moved")
		}
		if read(t, filepath.Join(home, "otherdisk", "b.png")) != "b" || read(t, filepath.Join(home, "to", "b.png")) != "b" {
			t.Fatal("b.png was not copied from its disk")
		}
		// A move from another disk is a copy, then the original removed.
		made, err = h.Place(ctx, []string{"~/otherdisk/b.png"}, "~/here", Moving, KeepBoth, nil)
		if err != nil || !made[0].Moved {
			t.Fatalf("a move across disks: %+v %v", made, err)
		}
		if _, err := os.Stat(filepath.Join(home, "otherdisk", "b.png")); !os.IsNotExist(err) {
			t.Fatal("the original stayed on its disk")
		}
	})
}

func TestAnUndoPutsItemsExactlyWhereTheyWere(t *testing.T) {
	hosts(t, func(t *testing.T, h *Host, home string, linux bool) {
		ctx := context.Background()
		write(t, filepath.Join(home, "sorted", "a.png"), "a")
		write(t, filepath.Join(home, "taken", "b.png"), "b")
		write(t, filepath.Join(home, "sorted", "b.png"), "b2")
		made, err := h.PlaceExact(ctx, []string{"~/sorted/a.png"}, []string{"~/gone/again/a.png"}, true)
		if err != nil || len(made) != 1 || made[0].To != filepath.Join(home, "gone", "again", "a.png") || !made[0].Moved {
			t.Fatalf("PlaceExact = %+v %v", made, err)
		}
		if _, err := h.PlaceExact(ctx, []string{"~/sorted/b.png"}, []string{"~/taken/b.png"}, true); err == nil ||
			!strings.Contains(err.Error(), "is taken") {
			t.Fatalf("an exact place taken: %v", err)
		}
		if read(t, filepath.Join(home, "taken", "b.png")) != "b" {
			t.Fatal("an exact place replaced what was there")
		}
	})
}

func TestPermissionsAreSet(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		write(t, filepath.Join(home, "run.sh"), "#!/bin/sh")
		if _, err := h.SetMode("~/run.sh", 0o750); err != nil {
			t.Fatal(err)
		}
		if st, _ := os.Stat(filepath.Join(home, "run.sh")); st.Mode().Perm() != 0o750 {
			t.Fatalf("mode %o", st.Mode().Perm())
		}
	})
}

func TestAStoppedCopyLeavesNothingHalfMade(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		write(t, filepath.Join(home, "big", "one"), "x")
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		made, err := h.Place(ctx, []string{"~/big"}, "~/copies", Copying, KeepBoth, nil)
		if err == nil || len(made) != 0 {
			t.Fatalf("a stopped copy: %v %v", made, err)
		}
		if _, err := os.Stat(filepath.Join(home, "copies", "big")); !os.IsNotExist(err) {
			t.Fatal("a stopped copy left its part behind")
		}
	})
}
