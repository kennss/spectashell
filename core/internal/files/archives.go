// archives.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: Compress and Extract for the file manager (Docs/design/03-FILES.md §2, after
// SiliconDesk's sdfile): items put in one zip beside them, and a zip or tar archive taken apart
// beside itself — both run on the host, so an archive never travels through the device.
//
// Notes:
// - sdfile wrote and read archives in Python on the host; sdTerm has nothing of its own there, so
//   it uses what the host has, in this order. Making a zip: zip, then bsdtar (a Mac's tar, and
//   FreeBSD's), then python3's zipfile (which stores what a link points to, not the link). Opening
//   a zip: unzip, bsdtar, python3. A tar of any compression: tar, which tells it by itself. A host
//   with none of them is told which it lacks. Where no command runs (the iPad's own files), Go
//   makes and opens them (ziptar.go).
// - Nothing half made is ever left looking whole: a zip is written under a hidden name and renamed
//   into place; an archive is taken apart in a hidden `.<archive>.extracting` folder beside it,
//   which is moved into place when complete and removed when stopped or failed.
// - An archive never writes outside its folder (sdfile's rule): unzip, bsdtar, GNU tar and python3
//   all strip absolute names and refuse `..` (checked 2026-10-24: unzip and python3 put
//   "../escaped.txt" inside, bsdtar refused it and failed); then, in the staging folder, links
//   pointing outside it are removed and said, set-id bits are dropped, and pipes, sockets and
//   devices are removed.
// - An archive of one item gives that item; of several, a folder named after the archive
//   ("photos.tar.gz" → "photos"); each a name taken numbered.

package files

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
	"strings"
)

// toolsScript prints the tools of these, and bsdtar when the host's tar is libarchive's.
const toolsScript = `for t in zip unzip python3 vipsthumbnail magick convert ffmpeg sips pdftoppm; do
  command -v "$t" >/dev/null 2>&1 && echo "$t"
done
tar --version 2>/dev/null | head -n 1 | grep -q bsdtar && echo bsdtar
true`

// has says whether the host has tool, asking once per connection.
func (h *Host) has(tool string) bool {
	if h.sh == nil {
		return false // nothing runs here: Go does the work
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.tools == nil {
		h.tools = map[string]bool{}
		out, err := h.run(nil, "sh -c "+quote(toolsScript))
		if err == nil {
			for _, t := range lines(out) {
				h.tools[t] = true
			}
		}
	}
	return h.tools[tool]
}

// Compress puts paths, all items of one folder, in one zip archive there named name (".zip"
// added when missing; a name taken numbered).
func (h *Host) Compress(ctx context.Context, paths []string, name string) (Change, error) {
	if len(paths) == 0 {
		return Change{}, errors.New("nothing to compress")
	}
	dir := path.Dir(h.Expand(paths[0]))
	names := make([]string, len(paths))
	for i, p := range paths {
		p = h.Expand(p)
		if path.Dir(p) != dir {
			return Change{}, errors.New("the items to compress are in different folders")
		}
		names[i] = path.Base(p)
	}
	name = cleanName(name)
	if !strings.HasSuffix(strings.ToLower(name), ".zip") {
		name += ".zip"
	}
	part := path.Join(dir, "."+name+".sdterm-part")
	if err := h.compressInto(ctx, dir, names, part); err != nil {
		h.remove(part)
		return Change{}, err
	}
	for {
		to := h.freeName(dir, name)
		err := h.rename(part, to)
		if err == nil {
			return Change{To: to}, nil
		}
		if !h.exists(to) { // not a name taken meanwhile
			h.remove(part)
			return Change{}, err
		}
	}
}

// compressInto writes names, items of dir, into the zip part: with the host's tools, or Go's.
func (h *Host) compressInto(ctx context.Context, dir string, names []string, part string) error {
	if h.sh == nil {
		return h.zipHere(ctx, dir, names, part)
	}
	var args []string
	switch {
	case h.has("zip"):
		// zip reads names as options unless they are paths: "./-x" is stored as "-x".
		args = []string{"sh", "-c", `cd "$1" && shift && part=$1 && shift && exec zip -q -r -y "$part" "$@"`, "sh", dir, part}
		for _, n := range names {
			args = append(args, "./"+n)
		}
	case h.has("bsdtar"):
		args = append([]string{"tar", "--format", "zip", "-cf", part, "-C", dir, "--"}, names...)
	case h.has("python3"):
		args = []string{"sh", "-c", `cd "$1" && shift && exec python3 -m zipfile -c "$@"`, "sh", dir, part}
		for _, n := range names {
			args = append(args, "./"+n)
		}
	default:
		return errors.New("this host has no zip, bsdtar or python3 to make an archive with")
	}
	return h.runUntilStopped(ctx, args...)
}

// archiveKinds are the names Extract knows, longest first, and whether each is a zip.
var archiveKinds = []struct {
	ext string
	zip bool
}{
	{".tar.gz", false}, {".tar.bz2", false}, {".tar.xz", false}, {".tar.zst", false},
	{".tgz", false}, {".tbz2", false}, {".tbz", false}, {".txz", false}, {".tar", false}, {".zip", true},
}

// ArchiveKind is name's archive extension and whether it is a zip; "" when Extract cannot open it.
func ArchiveKind(name string) (string, bool) {
	lower := strings.ToLower(name)
	for _, k := range archiveKinds {
		if strings.HasSuffix(lower, k.ext) && len(lower) > len(k.ext) {
			return name[len(name)-len(k.ext):], k.zip
		}
	}
	return "", false
}

// Extract takes archive apart beside it, and says how many links it left out for pointing
// outside the archive.
func (h *Host) Extract(ctx context.Context, archive string) (Change, int, error) {
	if h.fs == nil {
		return Change{}, 0, ErrNoSFTP // the staging folder is checked over SFTP
	}
	archive = h.Expand(archive)
	ext, isZip := ArchiveKind(path.Base(archive))
	if ext == "" {
		return Change{}, 0, fmt.Errorf("%q is not an archive this can open (zip, tar)", path.Base(archive))
	}
	var args []string
	dir := path.Dir(archive)
	stage := h.freeName(dir, "."+path.Base(archive)+".extracting")
	switch {
	case h.sh == nil:
		// Go takes it apart (ziptar.go).
	case !isZip:
		args = []string{"tar", "-xf", archive, "-C", stage, "--no-same-owner"}
	case h.has("unzip"):
		// unzip ends with 1 for warnings (an absolute name stripped): the archive was taken apart.
		args = []string{"sh", "-c", `unzip -q "$1" -d "$2"; s=$?; [ "$s" -le 1 ] || exit "$s"`, "sh", archive, stage}
	case h.has("bsdtar"):
		args = []string{"tar", "-xf", archive, "-C", stage, "--no-same-owner"}
	case h.has("python3"):
		args = []string{"python3", "-m", "zipfile", "-e", archive, stage}
	default:
		return Change{}, 0, errors.New("this host has no unzip, bsdtar or python3 to open a zip with")
	}
	if err := h.fs.Mkdir(stage); err != nil {
		return Change{}, 0, describe(err, stage)
	}
	fail := func(err error) (Change, int, error) {
		_ = h.removeTree(context.Background(), stage)
		return Change{}, 0, err
	}
	var err error
	if h.sh == nil {
		err = h.unpackHere(ctx, archive, ext, isZip, stage)
	} else {
		err = h.runUntilStopped(ctx, args...)
	}
	if err != nil {
		return fail(err)
	}
	outside, err := h.makeSafe(stage)
	if err != nil {
		return fail(err)
	}
	top, err := h.fs.ReadDir(stage)
	if err != nil {
		return fail(describe(err, stage))
	}
	var to string
	switch len(top) {
	case 0:
		return fail(fmt.Errorf("%q holds nothing", path.Base(archive)))
	case 1:
		to = h.freeName(dir, top[0].Name())
		if err := h.rename(path.Join(stage, top[0].Name()), to); err != nil {
			return fail(err)
		}
		_ = h.fs.Remove(stage)
	default:
		stem := strings.TrimSuffix(path.Base(archive), ext)
		to = h.freeName(dir, cleanName(stem))
		if err := h.rename(stage, to); err != nil {
			return fail(err)
		}
	}
	return Change{From: archive, To: to}, outside, nil
}

// makeSafe goes through what an archive put in stage: links pointing outside stage are removed
// (and counted), as are pipes, sockets and devices, and set-id bits are dropped.
func (h *Host) makeSafe(stage string) (int, error) {
	outside := 0
	folders := []string{stage}
	for len(folders) > 0 {
		dir := folders[len(folders)-1]
		folders = folders[:len(folders)-1]
		infos, err := h.fs.ReadDir(dir)
		if err != nil {
			return outside, describe(err, dir)
		}
		for _, info := range infos {
			p := path.Join(dir, info.Name())
			mode := info.Mode()
			switch {
			case mode&os.ModeSymlink != 0:
				target, err := h.fs.ReadLink(p)
				if err != nil || !within(stage, dir, target) {
					if err := h.fs.Remove(p); err != nil {
						return outside, describe(err, p)
					}
					outside++
				}
			case mode&(os.ModeNamedPipe|os.ModeSocket|os.ModeDevice|os.ModeCharDevice) != 0:
				if err := h.fs.Remove(p); err != nil {
					return outside, describe(err, p)
				}
			case info.IsDir():
				folders = append(folders, p)
				fallthrough
			default:
				if mode&(os.ModeSetuid|os.ModeSetgid) != 0 {
					if err := h.fs.Chmod(p, mode&^(os.ModeSetuid|os.ModeSetgid)&(os.ModePerm|os.ModeSticky)); err != nil {
						return outside, describe(err, p)
					}
				}
			}
		}
	}
	return outside, nil
}

// within says whether a link in dir naming target stays inside root.
func within(root, dir, target string) bool {
	if path.IsAbs(target) {
		return false
	}
	resolved := path.Join(dir, target)
	return resolved == root || strings.HasPrefix(resolved, root+"/")
}
