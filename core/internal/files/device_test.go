// device_test.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-12-13
//
// Purpose: this device's own files as a Host (device.go, Docs/design/03-FILES.md §2.1), and the
// copy between two places (between.go). Every test of the file manager runs on the device too
// (both, hosts); these try what is the device's alone: the iPad's way, without commands, keeping
// its Trash with records in Go; its places, its home only; a zip and a tar made and taken apart in
// Go, links kept and names that climb out left out; and items copied between a host and the device,
// both ways, with a name taken asked about, the progress counted, and a stop leaving nothing.

//go:build unix

package files

import (
	"archive/tar"
	"archive/zip"
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/spectashell/core/internal/sshtest"
)

// otherDisk is the device's files with the folder other on a disk of its own, as the stand-in
// stat makes it for the commands.
type otherDisk struct {
	deviceFiles
	other string
}

func (o otherDisk) disk(p string) (uint64, error) {
	if p == o.other || strings.HasPrefix(p, o.other+"/") {
		return 4242, nil
	}
	return o.deviceFiles.disk(p)
}

// onDevice runs test on this machine's own files as the app reaches them: with the Mac's shell
// (HOME the test's home, so its Trash is the home's; env set for its commands), and without
// commands, as on the iPad (its Trash freedesktop.org's in the home, and the home's otherdisk on a
// disk of its own). linux says the Trash keeps records in freedesktop.org's place.
func onDevice(t *testing.T, test func(t *testing.T, h *Host, home string, linux bool), env ...string) {
	t.Run("device", func(t *testing.T) {
		home := t.TempDir()
		t.Setenv("HOME", home)
		for _, kv := range env {
			k, v, _ := strings.Cut(kv, "=")
			t.Setenv(k, v)
		}
		h, err := newDevice(home, filepath.Join(home, "Downloads"), "", localShell(), false)
		if err != nil {
			t.Fatal(err)
		}
		test(t, h, home, runtime.GOOS != "darwin")
	})
	t.Run("device-without-commands", func(t *testing.T) {
		home := t.TempDir()
		h, err := newDevice(home, filepath.Join(home, "Downloads"), filepath.Join(home, ".local", "share", "Trash"), nil, true)
		if err != nil {
			t.Fatal(err)
		}
		h.fs = otherDisk{other: filepath.Join(home, "otherdisk")}
		test(t, h, home, true)
	})
}

func TestTheDeviceNeedsItsFoldersAndATrashWithoutCommands(t *testing.T) {
	if _, err := newDevice("relative", "/tmp", "", localShell(), false); err == nil {
		t.Fatal("a relative home was taken")
	}
	if _, err := newDevice("/tmp", "/tmp", "", nil, true); err == nil {
		t.Fatal("a device without commands was made without a Trash")
	}
	h, err := newDevice(t.TempDir(), t.TempDir(), t.TempDir(), nil, true)
	if err != nil || !h.SFTP() {
		t.Fatalf("newDevice = %v (files %v)", err, h != nil && h.SFTP())
	}
	if places, disks, err := h.Places(); err != nil || len(places) != 1 || places[0].Kind != PlaceHome || len(disks) != 0 {
		t.Fatalf("the iPad's places: %+v %+v %v", places, disks, err)
	}
}

// sftpHost is a host with SFTP whose home is home (this machine, through the test server).
func sftpHost(t *testing.T, home string) *Host {
	t.Helper()
	s := (&sshtest.Server{Password: "pw", Home: home, SFTP: true}).Start(t)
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
	return h
}

// bareDevice is this machine's files the iPad's way: no commands, its Trash in home.
func bareDevice(t *testing.T, home string) *Host {
	t.Helper()
	h, err := newDevice(home, filepath.Join(home, "Downloads"), filepath.Join(home, ".local", "share", "Trash"), nil, true)
	if err != nil {
		t.Fatal(err)
	}
	return h
}

func TestTheIPadsTrashRecordsItsOwnItemsRelativeToItsFolder(t *testing.T) {
	// iOS may move the app's folder at an update: a record relative to the Documents the Trash is
	// in still names the item's place after it moved.
	before, after := t.TempDir(), t.TempDir()
	h, err := newDevice(before, before, filepath.Join(before, ".Trash"), nil, true)
	if err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(before, "renders", "a.png"), "a")
	went, err := h.Trash(context.Background(), []string{"~/renders/a.png"})
	if err != nil {
		t.Fatal(err)
	}
	if info := read(t, filepath.Join(before, ".Trash", "info", "a.png.trashinfo")); !strings.Contains(info, "\nPath=renders/a.png\n") {
		t.Fatalf("the record:\n%s", info)
	}
	// The app's folder moved: the same Trash, read from its new place.
	if err := os.Rename(before, filepath.Join(after, "moved")); err != nil {
		t.Fatal(err)
	}
	moved := filepath.Join(after, "moved")
	h, _ = newDevice(moved, moved, filepath.Join(moved, ".Trash"), nil, true)
	back, err := h.PutBack(context.Background(), []string{filepath.Join(moved, ".Trash", "files", filepath.Base(went[0].To))},
		nil, KeepBoth, nil)
	if err != nil || len(back) != 1 || back[0].To != filepath.Join(moved, "renders", "a.png") || read(t, back[0].To) != "a" {
		t.Fatalf("Put Back after the move: %+v %v", back, err)
	}
}

func TestItemsAreCopiedBetweenAHostAndTheDeviceBothWays(t *testing.T) {
	hostHome, deviceHome := t.TempDir(), t.TempDir()
	host, device := sftpHost(t, hostHome), bareDevice(t, deviceHome)
	ctx := context.Background()
	write(t, filepath.Join(hostHome, "models", "sd.safetensors"), strings.Repeat("w", 300_000))
	write(t, filepath.Join(hostHome, "models", "loras", "a.safetensors"), "lora")
	if err := os.Symlink("sd.safetensors", filepath.Join(hostHome, "models", "latest")); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(filepath.Join(hostHome, "models", "loras", "a.safetensors"), 0o600); err != nil {
		t.Fatal(err)
	}
	write(t, filepath.Join(hostHome, "run.sh"), "#!/bin/sh")
	os.Chmod(filepath.Join(hostHome, "run.sh"), 0o755)
	write(t, filepath.Join(deviceHome, "run.sh"), "mine")

	var calls int
	var lastDone, lastTotal int64
	progress := func(done, total int64, name string) {
		calls++
		if done < lastDone || name == "" {
			t.Errorf("progress went back or named nothing: %d after %d, %q", done, lastDone, name)
		}
		lastDone, lastTotal = done, total
	}
	var asked []Taken
	ask := func(_ context.Context, taken Taken) (Choice, bool, error) {
		asked = append(asked, taken)
		return ChooseKeepBoth, false, nil
	}
	made, err := Between(ctx, host, []string{"~/models", "~/run.sh"}, device, "~", Ask, ask, progress)
	if err != nil || len(made) != 2 {
		t.Fatalf("Between = %+v %v", made, err)
	}
	if made[0].From != filepath.Join(hostHome, "models") || made[0].To != filepath.Join(deviceHome, "models") || made[0].Moved {
		t.Fatalf("the folder: %+v", made[0])
	}
	if made[1].To != filepath.Join(deviceHome, "run 2.sh") || len(asked) != 1 || asked[0].Existing.Name != "run.sh" ||
		asked[0].Incoming.Dir != hostHome || asked[0].Folder != deviceHome {
		t.Fatalf("the name taken: %+v, asked %+v", made[1], asked)
	}
	want := int64(300_000 + len("lora") + len("#!/bin/sh"))
	if lastDone != want || lastTotal != want || calls == 0 {
		t.Fatalf("progress %d of %d in %d calls, want %d", lastDone, lastTotal, calls, want)
	}
	if read(t, filepath.Join(deviceHome, "models", "loras", "a.safetensors")) != "lora" ||
		read(t, filepath.Join(deviceHome, "run.sh")) != "mine" || read(t, filepath.Join(deviceHome, "run 2.sh")) != "#!/bin/sh" {
		t.Fatal("the copies hold the wrong bytes")
	}
	if target, err := os.Readlink(filepath.Join(deviceHome, "models", "latest")); err != nil || target != "sd.safetensors" {
		t.Fatalf("the link: %q %v", target, err)
	}
	if st, _ := os.Stat(filepath.Join(deviceHome, "models", "loras", "a.safetensors")); st.Mode().Perm() != 0o600 {
		t.Fatalf("the mode: %o", st.Mode().Perm())
	}
	src, _ := os.Stat(filepath.Join(hostHome, "run.sh"))
	if st, _ := os.Stat(filepath.Join(deviceHome, "run 2.sh")); !st.ModTime().Equal(src.ModTime().Truncate(1e9)) &&
		!st.ModTime().Equal(src.ModTime()) || st.Mode().Perm() != 0o755 {
		t.Fatalf("the time or mode: %v %o, the original's %v", st.ModTime(), st.Mode().Perm(), src.ModTime())
	}
	if _, err := os.Stat(filepath.Join(hostHome, "models", "sd.safetensors")); err != nil {
		t.Fatal("the original went: a copy between places keeps it")
	}

	// And back to the host, replacing what is there: the old item goes to the host's Trash.
	write(t, filepath.Join(deviceHome, "notes.md"), "from the iPad")
	write(t, filepath.Join(hostHome, "notes.md"), "old notes")
	made, err = Between(ctx, device, []string{"~/notes.md"}, host, "~", Replace, nil, nil)
	if err != nil || len(made) != 1 || made[0].Replaced == "" || read(t, filepath.Join(hostHome, "notes.md")) != "from the iPad" ||
		read(t, made[0].Replaced) != "old notes" {
		t.Fatalf("back with Replace: %+v %v", made, err)
	}
	if leftovers, _ := filepath.Glob(filepath.Join(hostHome, ".*sdterm-part*")); len(leftovers) != 0 {
		t.Fatalf("left behind: %v", leftovers)
	}
}

func TestAStoppedCopyBetweenPlacesLeavesNothingAndPutsBackWhatItReplaced(t *testing.T) {
	hostHome, deviceHome := t.TempDir(), t.TempDir()
	host, device := sftpHost(t, hostHome), bareDevice(t, deviceHome)
	write(t, filepath.Join(hostHome, "big", "one.bin"), strings.Repeat("x", 4<<20))
	write(t, filepath.Join(deviceHome, "big", "kept"), "mine")
	ctx, cancel := context.WithCancel(context.Background())
	made, err := Between(ctx, host, []string{"~/big"}, device, "~", Replace, nil, func(done, _ int64, _ string) {
		if done > 1<<20 {
			cancel()
		}
	})
	if !errors.Is(err, context.Canceled) || len(made) != 0 {
		t.Fatalf("a stopped copy: %+v %v", made, err)
	}
	if read(t, filepath.Join(deviceHome, "big", "kept")) != "mine" {
		t.Fatal("the item replaced was not put back")
	}
	entries, _ := os.ReadDir(deviceHome)
	for _, e := range entries {
		if strings.Contains(e.Name(), "sdterm-part") {
			t.Fatalf("a part was left: %s", e.Name())
		}
	}
	// Into what is not a folder, nothing starts.
	if _, err := Between(context.Background(), host, []string{"~/big"}, device, "~/big/kept", KeepBoth, nil, nil); err == nil ||
		!strings.Contains(err.Error(), "not a folder") {
		t.Fatalf("into a file: %v", err)
	}
}

func TestWithoutCommandsGoZipsAndUnpacksKeepingLinksAndLeavingOutWhatClimbsOut(t *testing.T) {
	home := t.TempDir()
	h := bareDevice(t, home)
	ctx := context.Background()
	write(t, filepath.Join(home, "set", "a.png"), "a")
	os.Symlink("a.png", filepath.Join(home, "set", "same"))
	made, err := h.Compress(ctx, []string{"~/set"}, "set")
	if err != nil || made.To != filepath.Join(home, "set.zip") {
		t.Fatalf("Compress = %+v %v", made, err)
	}
	z, err := zip.OpenReader(made.To)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, f := range z.File {
		names = append(names, f.Name)
	}
	z.Close()
	if got := strings.Join(names, " "); got != "set/ set/a.png set/same" {
		t.Fatalf("the zip holds %q", got)
	}
	out, outside, err := h.Extract(ctx, made.To)
	if err != nil || outside != 0 || out.To != filepath.Join(home, "set 2") {
		t.Fatalf("Extract = %+v %d %v", out, outside, err)
	}
	if target, err := os.Readlink(filepath.Join(out.To, "same")); err != nil || target != "a.png" {
		t.Fatalf("the link: %q %v", target, err)
	}

	// A tar whose names climb out, with a Mac's metadata and a link outside: only what is inside.
	var b bytes.Buffer
	tw := tar.NewWriter(&b)
	add := func(name string, typ byte, body, link string) {
		tw.WriteHeader(&tar.Header{Name: name, Typeflag: typ, Size: int64(len(body)), Linkname: link, Mode: 0o4755})
		tw.Write([]byte(body))
	}
	add("._box", tar.TypeReg, "metadata", "")
	add("box/", tar.TypeDir, "", "")
	add("box/a.txt", tar.TypeReg, "a", "")
	add("box/._a.txt", tar.TypeReg, "metadata", "")
	add("../escaped.txt", tar.TypeReg, "out", "")
	add("/abs.txt", tar.TypeReg, "abs", "")
	add("box/passwd", tar.TypeSymlink, "", "/etc/passwd")
	add("box/fifo", tar.TypeFifo, "", "")
	tw.Close()
	write(t, filepath.Join(home, "in", "box.tar"), b.String())
	out, outside, err = h.Extract(ctx, "~/in/box.tar")
	if err != nil || outside != 1 || out.To != filepath.Join(home, "in", "box") {
		t.Fatalf("Extract = %+v %d %v", out, outside, err)
	}
	var got []string
	filepath.Walk(filepath.Join(home, "in"), func(p string, info os.FileInfo, _ error) error {
		got = append(got, strings.TrimPrefix(p, filepath.Join(home, "in")))
		return nil
	})
	// "/abs.txt" made relative is a second item at the top: the two go in a folder named after it.
	if strings.Join(got, " ") != " /box /box/abs.txt /box/box /box/box/a.txt /box.tar" {
		t.Fatalf("taken apart: %q", got)
	}
	if st, _ := os.Stat(filepath.Join(out.To, "box", "a.txt")); st.Mode()&os.ModeSetuid != 0 {
		t.Fatal("a set-id bit was kept")
	}
	if _, err := os.Stat(filepath.Join(home, "escaped.txt")); !os.IsNotExist(err) {
		t.Fatal("a name climbed out")
	}
}
