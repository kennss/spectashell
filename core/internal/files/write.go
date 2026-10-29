// write.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: a text file of a host saved from the file manager's viewer (Docs/design/03-FILES.md §2):
// its new contents written only when the file is as the viewer read it, and never left half
// written.
//
// Notes:
// - "As it was read" is its size, its time and the SHA-256 of all its bytes: SFTP gives the time
//   in whole seconds, so a change made within the second the file was read, keeping its size,
//   would pass on the time alone. The file is read again to hash it, at most ReadLimit bytes, the
//   most the viewer edits. The size and time are looked at once more just before the file is
//   replaced.
// - The contents go to a hidden file beside the original (`.<name>.sdterm-save-<random>`), which
//   takes the original's mode and is renamed over it in one step (posix-rename@openssh.com, else
//   `mv -f` on the host): a cut connection leaves the original whole. A file another account
//   owns, which the user may write, is written in place instead, so its owner stays (a rename
//   would make it the user's).
// - A link is saved through: its target is the file written, and the link stays a link. The links
//   are followed here, not by the server's realpath, which only OpenSSH's resolves.

package files

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strconv"
	"strings"
)

// Saved is a file as Write left it: its size, time and digest, or, when it had changed since it
// was read and was not written, its size and time now.
type Saved struct {
	Size, Modified int64
	Digest         []byte
	Changed        bool
}

// Write saves data as p's contents when p is as it was read — its size, time and SHA-256 those
// given — or whatever it holds when force.
func (h *Host) Write(p string, data []byte, size, modified int64, digest []byte, force bool) (Saved, error) {
	if h.fs == nil {
		return Saved{}, ErrNoSFTP
	}
	if int64(len(data)) > ReadLimit {
		return Saved{}, fmt.Errorf("the text is over %d MiB, more than the viewer saves", ReadLimit>>20)
	}
	p, err := h.throughLinks(h.Expand(p))
	if err != nil {
		return Saved{}, err
	}
	st, err := h.fs.Stat(p)
	if err != nil {
		return Saved{}, describe(err, p)
	}
	if st.IsDir() {
		return Saved{}, errors.New(p + " is a folder")
	}
	if !force {
		same, err := h.asRead(p, st, size, modified, digest)
		if err != nil {
			return Saved{}, err
		}
		if !same {
			return Saved{Size: st.Size(), Modified: st.ModTime().Unix(), Changed: true}, nil
		}
	}
	if h.ownedByAnother(st) {
		err = h.writeInPlace(p, data)
	} else {
		err = h.replace(p, data, st, force, size, modified)
	}
	if err != nil {
		return Saved{}, err
	}
	after, err := h.fs.Stat(p)
	if err != nil {
		return Saved{}, describe(err, p)
	}
	sum := sha256.Sum256(data)
	return Saved{Size: after.Size(), Modified: after.ModTime().Unix(), Digest: sum[:]}, nil
}

// throughLinks is the file p names, its links followed, as the kernel would follow them: SFTP's
// realpath resolves links on OpenSSH's server only (pkg/sftp's cleans the path), so they are
// read one by one, at most 40 deep (Linux's limit).
func (h *Host) throughLinks(p string) (string, error) {
	for range 40 {
		st, err := h.fs.Lstat(p)
		if err != nil || st.Mode()&os.ModeSymlink == 0 {
			return p, nil // not a link: the file itself, or not there (Stat says so)
		}
		target, err := h.fs.ReadLink(p)
		if err != nil {
			return "", describe(err, p)
		}
		if !path.IsAbs(target) {
			target = path.Join(path.Dir(p), target)
		}
		p = path.Clean(target)
	}
	return "", fmt.Errorf("%s: too many links", p)
}

// asRead says whether p, stat st, is as it was read: its size, time and SHA-256 those given.
func (h *Host) asRead(p string, st os.FileInfo, size, modified int64, digest []byte) (bool, error) {
	if st.Size() != size || st.ModTime().Unix() != modified {
		return false, nil
	}
	if len(digest) == 0 {
		return true, nil
	}
	if st.Size() > ReadLimit {
		return false, nil
	}
	f, err := h.fs.Open(p)
	if err != nil {
		return false, describe(err, p)
	}
	defer f.Close()
	sum := sha256.New()
	if _, err := io.Copy(sum, io.LimitReader(f, ReadLimit+1)); err != nil {
		return false, describe(err, p)
	}
	return bytes.Equal(sum.Sum(nil), digest), nil
}

// replace writes data to a hidden file beside p, with p's mode, and renames it over p; the hidden
// file is removed when anything fails. Unless force, p is looked at once more before the rename.
func (h *Host) replace(p string, data []byte, st os.FileInfo, force bool, size, modified int64) error {
	var random [6]byte
	if _, err := rand.Read(random[:]); err != nil {
		return err
	}
	temp := path.Join(path.Dir(p), "."+path.Base(p)+".sdterm-save-"+hex.EncodeToString(random[:]))
	f, err := h.fs.OpenFile(temp, os.O_WRONLY|os.O_CREATE|os.O_EXCL)
	if err != nil {
		return describe(err, path.Dir(p))
	}
	_, err = f.Write(data)
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err == nil {
		err = h.fs.Chmod(temp, fileMode(permissions(st.Mode())))
	}
	if err == nil && !force {
		if now, statErr := h.fs.Stat(p); statErr != nil || now.Size() != size || now.ModTime().Unix() != modified {
			err = errors.New("the file changed as it was being saved; nothing was changed")
		}
	}
	if err == nil {
		if err = h.fs.PosixRename(temp, p); err != nil {
			// A server without posix-rename@openssh.com: the host's own mv, a rename(2) as well.
			_, err = h.run(nil, "mv -f -- "+quote(temp)+" "+quote(p))
		}
	}
	if err != nil {
		_ = h.fs.Remove(temp)
		return describe(err, p)
	}
	return nil
}

// writeInPlace writes data over p's own bytes.
func (h *Host) writeInPlace(p string, data []byte) error {
	f, err := h.fs.OpenFile(p, os.O_WRONLY|os.O_TRUNC)
	if err != nil {
		return describe(err, p)
	}
	_, err = f.Write(data)
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	return describe(err, p)
}

// ownedByAnother says whether st belongs to an account other than the login's; false when either
// is not known.
func (h *Host) ownedByAnother(st os.FileInfo) bool {
	owner, ok := uidOf(st)
	if o, isDevice := h.fs.(ownerTeller); isDevice {
		_, _, owner, _, ok = o.owner(st)
	}
	if !ok {
		return false
	}
	uid := h.loginUID()
	return uid >= 0 && owner != uid
}

// loginUID is the login's user id (`id -u`), asked once per connection; -1 when not known.
func (h *Host) loginUID() int64 {
	h.mu.Lock()
	defer h.mu.Unlock()
	if !h.uidAsked {
		h.uidAsked, h.uid = true, -1
		if out, err := h.run(nil, "id -u"); err == nil {
			if n, err := strconv.ParseInt(strings.TrimSpace(out), 10, 64); err == nil {
				h.uid = n
			}
		}
	}
	return h.uid
}
