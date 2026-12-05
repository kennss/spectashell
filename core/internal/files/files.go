// files.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-05
//
// Purpose: a host's files over its SSH connection (Docs/design/03-FILES.md §1) — what the terminal
// needs where files meet it: a file dropped on a pane uploaded into the user's Downloads there, a
// path printed in a pane checked and downloaded to be opened on the device.
//
// Notes:
// - SFTP (github.com/pkg/sftp) when the host serves it; else commands on exec channels, one file
//   at a time over `cat`, as SiliconDesk's installer moves its binary — busybox and dropbear on a
//   router have no SFTP. Both ways behave alike; tests run each. This device's own files are a
//   Host too (device.go), read through Go's os, with the Mac's shell or none (fsys.go, shell.go).
// - Paths on the host are POSIX (package path, never filepath). A name given for an upload is cut
//   to its last element, so it cannot leave the folder.
// - An upload is written under a hidden temporary name beside its place and renamed into it, so a
//   cut-off transfer never leaves a file that looks whole. A name taken already gets " 2", " 3"…
//   before its extension, as the Finder names a second copy; the rename is the plain one, which
//   fails rather than replace a file made meanwhile, and the next name is tried.
// - Downloads is XDG's (`xdg-user-dir DOWNLOAD`, so a Korean desktop finds "다운로드"), else
//   ~/Downloads, as AirDrop puts what it receives (sdterm.md §2.5).
// - A printed path is resolved as SiliconDesk's termpaths.go resolvePrinted does: relative to the
//   folder it was printed in, `~` the home, `a/` and `b/` of git diff dropped when the path names
//   nothing as it is; the answer is the cleaned path, a symbolic link not followed.
// - Cancelling the context stops a transfer at its next block and removes its temporary file.
// - Every transfer keeps many of SFTP's blocks in flight both ways: a download through the file's
//   WriteTo, an upload through its ReadFrom (fsys.go), and a copy between places (copyAll) through
//   both at once, so one between two hosts waits on neither. One block per round trip had made an
//   upload over a 120 ms link from a phone about 260 KB/s (found 2026-12-05, latency_test.go).

package files

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
)

// Host is one host's files, or this device's.
type Host struct {
	// sh runs commands there; nil where none can (the iPad itself): the work is Go's.
	sh shell
	// fs is nil when the host serves no SFTP: commands do the work.
	fs fileSystem
	// Home and Downloads are the user's folders there.
	Home, Downloads string
	// device: this device's own files. confined: only the home and the folders the user picked can
	// be reached (iOS's sandbox), so the computer's root and disks are not offered.
	device, confined bool
	// trashHome is the Trash's folder, freedesktop.org's layout, where the work is Go's (device.go).
	trashHome string

	// mu guards what is asked of the host once and kept for the connection: where its Trash is
	// (trash.go), the tools it has (thumbs.go, archives.go) and the login's user id (write.go). A
	// Host is used by several requests at once.
	mu       sync.Mutex
	trash    *trashDirs
	tools    map[string]bool
	uidAsked bool
	uid      int64
}

// ErrNotFound is a path that names nothing on the host.
var ErrNotFound = errors.New("no such file on the host")

// Open reaches the host's files over conn: SFTP if it serves it, and the user's folders.
func Open(conn *ssh.Client) (*Host, error) {
	h := &Host{sh: sshShell{conn}}
	if client, err := sftp.NewClient(conn); err == nil {
		h.fs = sftpFiles{client}
	}
	out, err := h.run(nil, `sh -c 'printf "%s\n" "$HOME"; d=$(xdg-user-dir DOWNLOAD 2>/dev/null) || d=; `+
		`if [ -z "$d" ] || [ "$d" = "$HOME" ]; then d="$HOME/Downloads"; fi; printf "%s\n" "$d"'`)
	if err != nil {
		h.Close()
		return nil, fmt.Errorf("looking at the host's folders: %w", err)
	}
	lines := strings.Split(strings.TrimRight(out, "\n"), "\n")
	if len(lines) != 2 || !path.IsAbs(lines[0]) || !path.IsAbs(lines[1]) {
		h.Close()
		return nil, fmt.Errorf("the host named its folders %q", out)
	}
	h.Home, h.Downloads = lines[0], lines[1]
	return h, nil
}

// SFTP says whether the host serves SFTP.
func (h *Host) SFTP() bool { return h.fs != nil }

// Close ends the SFTP session; the connection stays.
func (h *Host) Close() {
	if h.fs != nil {
		h.fs.Close()
	}
}

// Resolve is, for each printed path, the absolute path it names from dir, or "" when it names
// nothing (see the notes).
func (h *Host) Resolve(dir string, printed []string) []string {
	out := make([]string, len(printed))
	for i, p := range printed {
		for _, candidate := range candidates(p) {
			full := h.absolute(candidate, dir)
			if full != "" && h.exists(full) {
				out[i] = full
				break
			}
		}
	}
	return out
}

// candidates are the ways a printed path may name a file, in order.
func candidates(printed string) []string {
	out := []string{printed}
	for _, prefix := range []string{"a/", "b/"} {
		if rest, ok := strings.CutPrefix(printed, prefix); ok {
			out = append(out, rest)
		}
	}
	return out
}

// absolute is p read from dir, `~` the home; "" when it is relative and there is no dir.
func (h *Host) absolute(p, dir string) string {
	switch {
	case p == "":
		return ""
	case p == "~" || strings.HasPrefix(p, "~/"):
		p = path.Join(h.Home, p[1:])
	case !path.IsAbs(p):
		if dir == "" {
			return ""
		}
		p = path.Join(dir, p)
	}
	return path.Clean(p)
}

// exists says whether p names something, a dangling link included.
func (h *Host) exists(p string) bool {
	if h.fs != nil {
		_, err := h.fs.Lstat(p)
		return err == nil
	}
	_, err := h.run(nil, "sh -c "+quote(`[ -e "$1" ] || [ -L "$1" ]`)+" sh "+quote(p))
	return err == nil
}

// Upload writes src (size bytes; -1 unknown) into dir on the host as name, or name 2, name 3…
// when it is taken, creating dir; progress gets the bytes sent so far. It returns the path made.
func (h *Host) Upload(ctx context.Context, dir, name string, src io.Reader, progress func(int64)) (string, error) {
	name = cleanName(name)
	if err := h.mkdirAll(dir); err != nil {
		return "", fmt.Errorf("making %s: %w", dir, err)
	}
	tmp := path.Join(dir, "."+name+".sdterm-part")
	counted := &counting{ctx: ctx, r: src, progress: progress}
	var err error
	if h.fs != nil {
		err = h.writeFile(tmp, counted)
	} else {
		err = h.runToEnd(ctx, counted, "sh -c "+quote(`umask 077; cat > "$1"`)+" sh "+quote(tmp))
	}
	if err == nil {
		err = ctx.Err() // a command that read to the end of a cancelled input
	}
	if err != nil {
		h.remove(tmp)
		if ctx.Err() != nil {
			return "", ctx.Err()
		}
		return "", err
	}
	for n := 1; n < 1000; n++ {
		final := path.Join(dir, numbered(name, n))
		if h.exists(final) {
			continue
		}
		if err := h.rename(tmp, final); err == nil {
			return final, nil
		} else if !h.exists(final) {
			h.remove(tmp)
			return "", err
		}
		// Made meanwhile: the next name.
	}
	h.remove(tmp)
	return "", fmt.Errorf("%s has too many files named %s", dir, name)
}

func (h *Host) writeFile(p string, src io.Reader) error {
	f, err := h.fs.OpenFile(p, os.O_WRONLY|os.O_CREATE|os.O_TRUNC)
	if err != nil {
		return err
	}
	_, err = io.Copy(f, src)
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	return err
}

// Download writes the host's file p to dst; progress gets the bytes received and the file's size.
func (h *Host) Download(ctx context.Context, p string, dst io.Writer, progress func(done, total int64)) error {
	total, err := h.size(p)
	if err != nil {
		return err
	}
	w := &countingWriter{ctx: ctx, w: dst, progress: func(n int64) { progress(n, total) }}
	if h.fs != nil {
		f, err := h.fs.Open(p)
		if err != nil {
			return err
		}
		defer f.Close()
		_, err = io.Copy(w, f)
		if err == nil {
			err = ctx.Err()
		}
		return err
	}
	if err := h.runIO(ctx, nil, w, "cat "+quote(p)); err != nil {
		return err
	}
	return ctx.Err()
}

// size is a regular file's size; ErrNotFound when p names nothing, an error for a folder.
func (h *Host) size(p string) (int64, error) {
	if h.fs != nil {
		fi, err := h.fs.Stat(p)
		if errors.Is(err, os.ErrNotExist) {
			return 0, ErrNotFound
		}
		if err != nil {
			return 0, err
		}
		if fi.IsDir() {
			return 0, fmt.Errorf("%s is a folder", p)
		}
		return fi.Size(), nil
	}
	out, err := h.run(nil, "sh -c "+quote(`if [ -d "$1" ]; then echo dir; elif [ -f "$1" ]; then wc -c < "$1"; else echo none; fi`)+
		" sh "+quote(p))
	if err != nil {
		return 0, err
	}
	switch s := strings.TrimSpace(out); s {
	case "none":
		return 0, ErrNotFound
	case "dir":
		return 0, fmt.Errorf("%s is a folder", p)
	default:
		return strconv.ParseInt(s, 10, 64)
	}
}

func (h *Host) mkdirAll(dir string) error {
	if h.fs != nil {
		return h.fs.MkdirAll(dir)
	}
	_, err := h.run(nil, "mkdir -p "+quote(dir))
	return err
}

func (h *Host) rename(from, to string) error {
	if h.fs != nil {
		return h.fs.Rename(from, to) // SSH_FXP_RENAME: fails when `to` exists
	}
	_, err := h.run(nil, "sh -c "+quote(`[ ! -e "$2" ] && [ ! -L "$2" ] && mv "$1" "$2"`)+" sh "+quote(from)+" "+quote(to))
	return err
}

func (h *Host) remove(p string) {
	if h.fs != nil {
		_ = h.fs.Remove(p)
		return
	}
	_, _ = h.run(nil, "rm -f "+quote(p))
}

// run runs command on an exec channel with stdin, and returns its output; a non-zero exit is an
// error with the first line it wrote to stderr.
func (h *Host) run(stdin io.Reader, command string) (string, error) {
	var out bytes.Buffer
	err := h.runIO(context.Background(), stdin, &out, command)
	return out.String(), err
}

// runIO runs command with stdin and stdout; when ctx ends first, the command is stopped, which
// stops its input and output (a `cat` still sending would otherwise wait for a reader).
func (h *Host) runIO(ctx context.Context, stdin io.Reader, stdout io.Writer, command string) error {
	if h.sh == nil {
		return errNoCommands
	}
	var stderr bytes.Buffer
	r, _, err := h.sh.start(command, stdin, stdout, &stderr, false)
	if err != nil {
		return err
	}
	done := make(chan struct{})
	defer close(done)
	go func() {
		select {
		case <-ctx.Done():
			r.stop()
		case <-done:
		}
	}()
	if err := r.wait(); err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if msg := strings.TrimSpace(stderr.String()); msg != "" {
			return errors.New(firstLine(msg))
		}
		return err
	}
	return nil
}

// endGrace is how long a command whose input was ended by a cancellation has to end on its own
// before it is stopped (runToEnd).
const endGrace = 10 * time.Second

// runToEnd runs command with stdin as its input and waits for it to end on its own: stdin ends
// when ctx is cancelled (counting's does), so the command reads to its end and exits, and what it
// made is there, finished, when this returns — to be removed. Stopped at once instead (runIO), it
// returned while the host's shell could still be opening its file, so a remove just then found
// nothing and the file was made after it (TestACancelledUploadLeavesNothing failed 2 runs in 60
// under load, 2026-11-01). A command that has not ended endGrace after a cancellation is stopped.
func (h *Host) runToEnd(ctx context.Context, stdin io.Reader, command string) error {
	if h.sh == nil {
		return errNoCommands
	}
	var stderr bytes.Buffer
	r, _, err := h.sh.start(command, stdin, io.Discard, &stderr, false)
	if err != nil {
		return err
	}
	done := make(chan struct{})
	defer close(done)
	go func() {
		select {
		case <-ctx.Done():
		case <-done:
			return
		}
		select {
		case <-time.After(endGrace):
			r.stop()
		case <-done:
		}
	}()
	if err := r.wait(); err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if msg := strings.TrimSpace(stderr.String()); msg != "" {
			return errors.New(firstLine(msg))
		}
		return err
	}
	return nil
}

func firstLine(s string) string {
	line, _, _ := bufio.NewReader(strings.NewReader(s)).ReadLine()
	return string(line)
}

// quote makes s one word for a POSIX shell.
func quote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

// cleanName is name's last element, never empty, "." or "..".
func cleanName(name string) string {
	name = path.Base(strings.ReplaceAll(name, "\x00", ""))
	if name == "/" || name == "." || name == ".." || name == "" {
		return "file"
	}
	return name
}

// numbered is name for n = 1, else name with " n" before its extension ("photo 2.png").
func numbered(name string, n int) string {
	if n == 1 {
		return name
	}
	ext := path.Ext(name)
	if ext == name { // ".bashrc": all stem
		ext = ""
	}
	stem := strings.TrimSuffix(name, ext)
	return fmt.Sprintf("%s %d%s", stem, n, ext)
}

// counting reads r, reporting the bytes read and stopping when ctx ends.
type counting struct {
	ctx      context.Context
	r        io.Reader
	n        int64
	progress func(int64)
}

func (c *counting) Read(p []byte) (int, error) {
	if err := c.ctx.Err(); err != nil {
		return 0, err
	}
	n, err := c.r.Read(p)
	c.n += int64(n)
	if n > 0 && c.progress != nil {
		c.progress(c.n)
	}
	return n, err
}

// copyAll copies src to dst until src ends, stopping at the next block when ctx ends; progress gets
// the bytes read so far. src is read on a goroutine into a pipe, so a host's file is read through
// its WriteTo, many blocks in flight, while dst's ReadFrom writes as many (see the notes).
func copyAll(ctx context.Context, dst io.Writer, src io.Reader, progress func(int64)) error {
	pr, pw := io.Pipe()
	read := make(chan error, 1)
	go func() {
		_, err := io.Copy(pw, src)
		pw.CloseWithError(err)
		read <- err
	}()
	_, err := io.Copy(dst, &counting{ctx: ctx, r: pr, progress: progress})
	// Writing stopped first (a failure, a stop): the reading stops at its next block.
	pr.CloseWithError(err)
	if readErr := <-read; err == nil && readErr != nil {
		err = readErr
	}
	return err
}

// countingWriter writes to w, reporting the bytes written and stopping when ctx ends.
type countingWriter struct {
	ctx      context.Context
	w        io.Writer
	n        int64
	progress func(int64)
}

func (c *countingWriter) Write(p []byte) (int, error) {
	if err := c.ctx.Err(); err != nil {
		return 0, err
	}
	n, err := c.w.Write(p)
	c.n += int64(n)
	if n > 0 && c.progress != nil {
		c.progress(c.n)
	}
	return n, err
}
