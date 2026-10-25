// places_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-25
//
// Purpose: the sidebar's places (places.go): the user's folders from user-dirs.dirs (a localised
// Desktop) or their English names, only those that exist, the ComfyUI folders in the home and the
// computer; the disks in a mountinfo (folders.py's rule: block devices outside the system's own
// mounts, network shares wherever they are, escapes read).

//go:build unix

package files

import (
	"os"
	"path/filepath"
	"testing"
)

func TestThePlacesAreTheUsersFoldersThatExist(t *testing.T) {
	both(t, func(t *testing.T, h *Host, home string) {
		if !h.SFTP() {
			return
		}
		write(t, filepath.Join(home, ".config", "user-dirs.dirs"),
			"# written by xdg-user-dirs-update\nXDG_DESKTOP_DIR=\"$HOME/바탕화면\"\nXDG_DOWNLOAD_DIR=\"$HOME/다운로드\"\n")
		for _, d := range []string{"바탕화면", "Documents", "ComfyUI", "comfyui-outputs", "Downloads"} {
			os.MkdirAll(filepath.Join(home, d), 0o755)
		}
		places, _, err := h.Places()
		if err != nil {
			t.Fatal(err)
		}
		if h.confined {
			// The iPad's own files: the app's home only.
			if len(places) != 1 || places[0] != (Place{PlaceHome, "Home", home}) {
				t.Fatalf("confined places %+v", places)
			}
			return
		}
		want := []Place{{PlaceHome, "Home", home}, {PlaceDesktop, "바탕화면", filepath.Join(home, "바탕화면")},
			{PlaceDocuments, "Documents", filepath.Join(home, "Documents")},
			{PlaceComfyUI, "ComfyUI", filepath.Join(home, "ComfyUI")},
			{PlaceComfyUI, "comfyui-outputs", filepath.Join(home, "comfyui-outputs")}, {PlaceComputer, "Computer", "/"}}
		// Downloads is 다운로드 by user-dirs, which does not exist: not offered.
		if len(places) != len(want) {
			t.Fatalf("places %+v", places)
		}
		for i := range want {
			if places[i] != want[i] {
				t.Fatalf("place %d = %+v, want %+v", i, places[i], want[i])
			}
		}
	})
}

func TestTheDisksAreReadFromMountinfo(t *testing.T) {
	mountinfo := `22 1 259:2 / / rw,relatime shared:1 - ext4 /dev/nvme0n1p2 rw
23 22 259:1 / /boot/efi rw,relatime shared:2 - vfat /dev/nvme0n1p1 rw
24 22 7:3 / /snap/core/1 ro,relatime shared:3 - squashfs /dev/loop3 ro
25 22 8:17 / /media/kennt/Big\040Disk rw,relatime shared:4 - exfat /dev/sdb1 rw
26 22 0:51 / /mnt/nas-home rw,relatime shared:5 - cifs //192.0.2.5/home rw
27 22 0:52 / /run/user/1000/doc rw - fuse.portal portal rw
28 22 0:53 / /mnt/data rw - btrfs /dev/sdc1 rw
29 22 0:53 / /mnt/data rw - btrfs /dev/sdc1 rw
`
	got := parseMountinfo(mountinfo)
	want := []Place{{PlaceDisk, "Big Disk", "/media/kennt/Big Disk"}, {PlaceDisk, "data", "/mnt/data"},
		{PlaceNetwork, "nas-home", "/mnt/nas-home"}}
	if len(got) != len(want) {
		t.Fatalf("disks %+v", got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("disk %d = %+v, want %+v", i, got[i], want[i])
		}
	}
}
