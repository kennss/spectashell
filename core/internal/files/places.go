// places.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: the places of a host for the file manager's sidebar (Docs/design/03-FILES.md §2), as
// SiliconDesk's folders.py finds them: the home, the user's Desktop, Documents and Downloads, the
// ComfyUI folders in the home, the computer's root, and the disks and shares mounted there.
//
// Notes:
// - The user's folders come from XDG user-dirs (~/.config/user-dirs.dirs, read rather than run),
//   so a desktop in another language finds "바탕화면" as the Desktop; without that file the
//   English names are used. Only folders that exist are offered, and none that is the home.
// - Disks on Linux come from /proc/self/mountinfo: block devices (/dev/…, not loop devices)
//   mounted anywhere but the system's own places, and network filesystems wherever they are, each
//   named after its mount point's last folder. Reading the list never looks inside a mount, so a
//   share that does not answer cannot hold the sidebar up. A Mac's are /Volumes' entries but the
//   link to the startup disk and the system's own.
// - The iPad's own files offer the home only (its app's Documents): iOS lets the app reach nothing
//   else of its own, and the folders the user picked in Files are the app's to offer.

package files

import (
	"io"
	"os"
	"path"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

// PlaceKind is what a place is, for its symbol.
type PlaceKind int

const (
	PlaceHome PlaceKind = iota + 1
	PlaceDesktop
	PlaceDocuments
	PlaceDownloads
	PlaceComfyUI
	PlaceComputer
	PlaceDisk
	PlaceNetwork
)

// Place is a folder the sidebar offers.
type Place struct {
	Kind       PlaceKind
	Name, Path string
}

var (
	userDirLine = regexp.MustCompile(`^\s*(XDG_[A-Z]+_DIR)\s*=\s*"(.*)"\s*$`)
	userDirs    = []struct {
		kind    PlaceKind
		key     string
		english string
	}{
		{PlaceDesktop, "XDG_DESKTOP_DIR", "Desktop"},
		{PlaceDocuments, "XDG_DOCUMENTS_DIR", "Documents"},
		{PlaceDownloads, "XDG_DOWNLOAD_DIR", "Downloads"},
	}
	// systemMounts are the system's own mount points, never disks; hiddenMounts the prefixes of
	// mounts a user never browses (snaps, containers, runtime). networkTypes are listed wherever
	// they are mounted. All three are folders.py's.
	systemMounts = map[string]bool{"/": true, "/boot": true, "/boot/efi": true, "/efi": true, "/home": true,
		"/usr": true, "/var": true, "/tmp": true, "/opt": true, "/srv": true}
	hiddenMounts = []string{"/snap/", "/var/", "/run/user/", "/run/docker", "/proc/", "/sys/", "/dev/", "/boot/"}
	networkTypes = map[string]bool{"nfs": true, "nfs4": true, "cifs": true, "smb3": true, "smbfs": true,
		"fuse.sshfs": true, "fuse.rclone": true, "fuse.davfs": true, "9p": true}
)

// Places is the host's places, then its disks.
func (h *Host) Places() ([]Place, []Place, error) {
	if h.fs == nil {
		return nil, nil, ErrNoSFTP
	}
	places := []Place{{PlaceHome, "Home", h.Home}}
	if h.confined {
		return places, nil, nil // the iPad's home only: the app reaches nothing else of its own
	}
	dirs := h.readUserDirs()
	for _, d := range userDirs {
		p, ok := dirs[d.key]
		if !ok {
			p = path.Join(h.Home, d.english)
		}
		if p != h.Home && h.isFolder(p) {
			places = append(places, Place{d.kind, path.Base(p), p})
		}
	}
	if infos, err := h.fs.ReadDir(h.Home); err == nil {
		var comfy []Place
		for _, info := range infos {
			p := path.Join(h.Home, info.Name())
			if strings.HasPrefix(strings.ToLower(info.Name()), "comfyui") && (info.IsDir() || h.isFolder(p)) {
				comfy = append(comfy, Place{PlaceComfyUI, info.Name(), p})
			}
		}
		sort.Slice(comfy, func(i, j int) bool { return comfy[i].Name < comfy[j].Name })
		places = append(places, comfy...)
	}
	places = append(places, Place{PlaceComputer, "Computer", "/"})
	return places, h.disks(), nil
}

// readUserDirs is user-dirs.dirs' folders by key, $HOME read as the home.
func (h *Host) readUserDirs() map[string]string {
	found := map[string]string{}
	text, err := h.readSmall(path.Join(h.Home, ".config", "user-dirs.dirs"), 64<<10)
	if err != nil {
		return found
	}
	for _, line := range strings.Split(text, "\n") {
		m := userDirLine.FindStringSubmatch(line)
		if m == nil {
			continue
		}
		value := strings.ReplaceAll(m[2], "$HOME", h.Home)
		if path.IsAbs(value) {
			found[m[1]] = path.Clean(value)
		}
	}
	return found
}

func (h *Host) isFolder(p string) bool {
	st, err := h.fs.Stat(p)
	return err == nil && st.IsDir()
}

// readSmall reads a file of at most limit bytes over SFTP.
func (h *Host) readSmall(p string, limit int64) (string, error) {
	f, err := h.fs.Open(p)
	if err != nil {
		return "", err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, limit))
	return string(b), err
}

// disks is Linux's from mountinfo, else a Mac's from /Volumes.
func (h *Host) disks() []Place {
	if text, err := h.readSmall("/proc/self/mountinfo", 4<<20); err == nil {
		return parseMountinfo(text)
	}
	infos, err := h.fs.ReadDir("/Volumes")
	if err != nil {
		return nil
	}
	var out []Place
	for _, info := range infos {
		// The startup disk is a link to /; com.apple.… are the system's (Time Machine's snapshots).
		if info.Mode()&os.ModeSymlink != 0 || strings.HasPrefix(info.Name(), "com.apple.") || strings.HasPrefix(info.Name(), ".") {
			continue
		}
		out = append(out, Place{PlaceDisk, info.Name(), path.Join("/Volumes", info.Name())})
	}
	return out
}

// parseMountinfo is the disks in a mountinfo, by mount point.
func parseMountinfo(text string) []Place {
	seen := map[string]bool{}
	var out []Place
	for _, line := range strings.Split(text, "\n") {
		left, right, ok := strings.Cut(line, " - ")
		fields, rest := strings.Fields(left), strings.Fields(right)
		if !ok || len(fields) < 5 || len(rest) < 2 {
			continue
		}
		mount, fstype, source := unescapeMount(fields[4]), rest[0], unescapeMount(rest[1])
		if systemMounts[mount] || seen[mount] {
			continue
		}
		hidden := false
		for _, prefix := range hiddenMounts {
			if strings.HasPrefix(mount, prefix) {
				hidden = true
				break
			}
		}
		if hidden {
			continue
		}
		block := strings.HasPrefix(source, "/dev/") && !strings.HasPrefix(source, "/dev/loop")
		if !block && !networkTypes[fstype] {
			continue
		}
		seen[mount] = true
		kind := PlaceDisk
		if networkTypes[fstype] {
			kind = PlaceNetwork
		}
		name := path.Base(strings.TrimRight(mount, "/"))
		out = append(out, Place{kind, name, mount})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out
}

// unescapeMount reads mountinfo's octal escapes (a space is \040).
func unescapeMount(field string) string {
	var b strings.Builder
	for i := 0; i < len(field); i++ {
		if field[i] == '\\' && i+3 < len(field) {
			if n, err := strconv.ParseUint(field[i+1:i+4], 8, 8); err == nil {
				b.WriteByte(byte(n))
				i += 3
				continue
			}
		}
		b.WriteByte(field[i])
	}
	return b.String()
}
