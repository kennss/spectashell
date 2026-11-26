// keeperprogram.go
// Author: Kennt Kim
// Created: 2026-11-26 · Last updated: 2026-11-26
//
// Purpose: the keeper program this Mac's local shells run (Docs/design/02-CONNECTIONS.md §1): a
// copy of the one the app carries, made once per build in a folder of the app's, so a keeper keeps
// its program on disk for as long as it runs, whatever happens to the app.
//
// Notes:
//   - Why (2026-11-26): a keeper ran its program from the app bundle (Contents/Helpers), and an
//     update deletes the old bundle — Sparkle swaps the new app in and removes the old one at once
//     (SUPlainInstaller performCleanup), and a user emptying the Trash does the same to an app
//     moved there. The keeper went on running its unlinked file, but macOS could no longer read
//     its identity (proc_pidpath failed for it), and its shells, which answer to it (keeper
//     spawn_darwin.go), were refused ~/Desktop, ~/Documents and ~/Downloads ("Operation not
//     permitted"), a new `claude` in them too, until the tab was closed.
//   - Each build's folder is <dir>/<build>/: the program as the app carries it — the app bundle,
//     spectashell-keeper.app, beside the link spectashell-keeper to its executable, as in
//     Contents/Helpers; a lone binary is copied as it is. It is made in a hidden folder beside
//     and renamed into place, so a build's folder is whole whenever it exists. macOS keeps the
//     bundle's privacy grant by its bundle id, at any path (02-CONNECTIONS.md §1), so the copy
//     asks nothing the app's did not.
//   - A build's folder is removed by Clean once no process of this user runs a program from it:
//     the keepers of that build, and what runs in their shells from it (a console, a page
//     command). Run holds a shared lock on the folder from making the copy to starting what runs
//     it, Clean an exclusive one, so two apps sharing the folder (a release and a debug build)
//     never remove a build the other is about to start.
//   - Not the installer's ~/.local/share/spectashell: a keeper running from there is one an SSH
//     connection to this Mac started (bus/keepers.go), not a local shell.

//go:build unix

package keeperprogram

import (
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"strings"

	"golang.org/x/sys/unix"

	"github.com/kennss/spectashell-keeper/host/hostkeeper"
	"github.com/kennss/spectashell-keeper/host/procs"
)

// Programs is the folder of the copies, for the program at Source, of build Build.
type Programs struct {
	// Dir holds a folder for each build; it is made private (0700) when missing.
	Dir string
	// Source is the program the app carries: Contents/Helpers/spectashell-keeper, a link to the
	// executable of the bundle beside it.
	Source string
	// Build is the folder's name: the keepers' build (Start.build), plain characters.
	Build string
}

// lockName is the file in Dir that Run and Clean lock.
const lockName = ".lock"

// newPrefix begins the hidden folders a copy is made in before it is renamed into place.
const newPrefix = ".new-"

// Run calls f with the path of this build's program, copied into Dir first when it is not there,
// while no Clean can remove it: f is to start what runs it.
func (p Programs) Run(f func(path string) error) error {
	if !hostkeeper.IsPlain(p.Build) {
		return fmt.Errorf("the keepers' build %q is not a plain name", p.Build)
	}
	unlock, err := p.lock(unix.LOCK_SH)
	if err != nil {
		return err
	}
	defer unlock()
	path, err := p.ensure()
	if err != nil {
		return err
	}
	return f(path)
}

// Clean removes the folders of other builds than this one that no process of this user runs a
// program from, and copies left half made.
func (p Programs) Clean() error {
	unlock, err := p.lock(unix.LOCK_EX)
	if err != nil {
		return err
	}
	defer unlock()
	entries, err := os.ReadDir(p.Dir)
	if err != nil {
		return err
	}
	pids := procs.Mine()
	if pids == nil {
		return errors.New("this user's processes cannot be listed")
	}
	inUse := map[string]bool{}
	for _, pid := range pids {
		if b := p.buildOf(procs.Executable(pid)); b != "" {
			inUse[b] = true
		}
	}
	var errs []error
	for _, e := range entries {
		name := e.Name()
		switch {
		case name == lockName, name == p.Build, inUse[name]:
			continue
		case strings.HasPrefix(name, newPrefix), e.IsDir():
			if err := os.RemoveAll(filepath.Join(p.Dir, name)); err != nil {
				errs = append(errs, err)
			}
		}
	}
	return errors.Join(errs...)
}

// buildOf is the build whose folder in Dir path is in; "" when it is in none.
func (p Programs) buildOf(path string) string {
	rest, ok := strings.CutPrefix(path, p.Dir+string(filepath.Separator))
	if !ok {
		return ""
	}
	build, _, ok := strings.Cut(rest, string(filepath.Separator))
	if !ok || strings.HasPrefix(build, newPrefix) {
		return ""
	}
	return build
}

// lock takes how (unix.LOCK_SH or LOCK_EX) on Dir's lock file, making Dir when missing, and
// returns what releases it.
func (p Programs) lock(how int) (func(), error) {
	if err := os.MkdirAll(p.Dir, 0o700); err != nil {
		return nil, err
	}
	f, err := os.OpenFile(filepath.Join(p.Dir, lockName), os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	for {
		err = unix.Flock(int(f.Fd()), how)
		if !errors.Is(err, unix.EINTR) {
			break
		}
	}
	if err != nil {
		f.Close()
		return nil, err
	}
	return func() { f.Close() }, nil // closing the file releases the lock
}

// ensure returns this build's program in Dir, copying the source there when it is not.
func (p Programs) ensure() (string, error) {
	name := filepath.Base(p.Source)
	final := filepath.Join(p.Dir, p.Build)
	program := filepath.Join(final, name)
	if isExecutable(program) {
		return program, nil
	}
	exe, err := filepath.EvalSymlinks(p.Source)
	if err != nil {
		return "", err
	}
	tmp, err := os.MkdirTemp(p.Dir, newPrefix) // private (0700), as the build's folder stays
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(tmp) // nothing left once renamed
	if bundle, inside := bundleOf(exe); bundle != "" {
		if err := copyTree(bundle, filepath.Join(tmp, filepath.Base(bundle))); err != nil {
			return "", err
		}
		if err := os.Symlink(filepath.Join(filepath.Base(bundle), inside), filepath.Join(tmp, name)); err != nil {
			return "", err
		}
	} else if err := copyFile(exe, filepath.Join(tmp, name)); err != nil {
		return "", err
	}
	if err := os.Rename(tmp, final); err != nil {
		// Another app sharing the folder made it first, between the check and now: its copy is
		// of the same build.
		if isExecutable(program) {
			return program, nil
		}
		return "", err
	}
	return program, nil
}

// bundleOf is the app bundle whose executable exe is (<x>.app/Contents/MacOS/<name>) and exe's
// path inside it; "" when exe is in none.
func bundleOf(exe string) (bundle, inside string) {
	macOS := filepath.Dir(exe)
	contents := filepath.Dir(macOS)
	app := filepath.Dir(contents)
	if filepath.Base(macOS) != "MacOS" || filepath.Base(contents) != "Contents" || filepath.Ext(app) != ".app" {
		return "", ""
	}
	return app, filepath.Join("Contents", "MacOS", filepath.Base(exe))
}

// copyTree copies the folder src to dst, which must not exist: folders, files with their modes,
// and links as links. A bundle holds nothing else; anything else is an error.
func copyTree(src, dst string) error {
	return filepath.WalkDir(src, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(src, path)
		if err != nil {
			return err
		}
		to := filepath.Join(dst, rel)
		info, err := d.Info()
		if err != nil {
			return err
		}
		switch mode := info.Mode(); {
		case mode.IsDir():
			return os.Mkdir(to, mode.Perm())
		case mode.IsRegular():
			return copyFile(path, to)
		case mode&fs.ModeSymlink != 0:
			target, err := os.Readlink(path)
			if err != nil {
				return err
			}
			return os.Symlink(target, to)
		default:
			return fmt.Errorf("%s is neither a folder, a file nor a link", path)
		}
	})
}

// copyFile copies the file src to dst, which must not exist, with src's permissions.
func copyFile(src, dst string) error {
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	info, err := in.Stat()
	if err != nil {
		return err
	}
	out, err := os.OpenFile(dst, os.O_WRONLY|os.O_CREATE|os.O_EXCL, info.Mode().Perm())
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		out.Close()
		return err
	}
	return out.Close()
}

// isExecutable says whether path, followed through links, is an executable file.
func isExecutable(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.Mode().IsRegular() && info.Mode().Perm()&0o111 != 0
}
