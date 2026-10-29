// walk.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-10-30
//
// Purpose: what the file manager reads below a folder (Docs/design/03-FILES.md §2, after
// SiliconDesk's sdfile): Get Info — an item's owner, group and last change, and a folder's size
// counted below it — and the search of a folder and its subfolders by name.
//
// Notes:
// - Both walk the folders over SFTP: one READDIR per folder brings every entry's size and type, so
//   nothing is read per file. Several folders are read at once (`walkers`), as SFTP answers
//   requests in parallel over one connection; a folder that may not be read is passed over.
// - Links are never followed (sdfile's rule): a link is counted as itself and found as itself, and
//   a folder it points to is not searched.
// - A name matches when it holds the text, case aside and in either Unicode form: a Mac host's
//   names are decomposed (NFD), what the user types composed (NFC).
// - This device's owner, group and change time are read from the item's own stat, not a command.
// - "Changed" is the inode's change time: Linux keeps no creation date that stat reports (sdfile's
//   info.py).

package files

import (
	"context"
	"errors"
	"os"
	"path"
	"strconv"
	"strings"
	"sync"

	"golang.org/x/text/unicode/norm"
)

// walkers is how many folders are read at once.
const walkers = 8

// walk reads root and every folder below it (links not followed; hidden ones only when hidden),
// calling visit with each folder and its entries, one call at a time. It ends when every folder
// is read, when ctx ends or when visit returns false.
func (h *Host) walk(ctx context.Context, root string, hidden bool, visit func(dir string, entries []os.FileInfo) bool) error {
	if h.fs == nil {
		return ErrNoSFTP
	}
	var (
		mu      sync.Mutex
		wake    = sync.NewCond(&mu)
		queue   = []string{root}
		pending = 1 // folders queued or being read
		stopped bool
		visitMu sync.Mutex
	)
	stop := func() {
		mu.Lock()
		stopped = true
		wake.Broadcast()
		mu.Unlock()
	}
	finished := make(chan struct{})
	defer close(finished)
	go func() {
		select {
		case <-ctx.Done():
			stop()
		case <-finished:
		}
	}()
	var wg sync.WaitGroup
	for range walkers {
		wg.Go(func() {
			for {
				mu.Lock()
				for len(queue) == 0 && pending > 0 && !stopped {
					wake.Wait()
				}
				if stopped || pending == 0 {
					mu.Unlock()
					return
				}
				dir := queue[len(queue)-1]
				queue = queue[:len(queue)-1]
				mu.Unlock()

				infos, err := h.fs.ReadDir(dir)
				var below []string
				keep := true
				if err == nil {
					for _, info := range infos {
						if info.IsDir() && info.Mode()&os.ModeSymlink == 0 && (hidden || !strings.HasPrefix(info.Name(), ".")) {
							below = append(below, path.Join(dir, info.Name()))
						}
					}
					visitMu.Lock()
					keep = visit(dir, infos)
					visitMu.Unlock()
				}
				mu.Lock()
				queue = append(queue, below...)
				pending += len(below) - 1
				if !keep {
					stopped = true
				}
				wake.Broadcast()
				mu.Unlock()
			}
		})
	}
	wg.Wait()
	return ctx.Err()
}

// Info is what Get Info shows beyond an item's entry: its owner and group, and its inode's last
// change (Unix seconds).
type Info struct {
	Entry        Entry
	Owner, Group string
	Changed      int64
}

// statScript prints its argument's owner, group and change time: GNU stat's --printf, else BSD
// stat's -f (a Mac).
const statScript = `stat --printf '%U\n%G\n%Z\n' -- "$1" 2>/dev/null || stat -f '%Su%n%Sg%n%c' -- "$1"`

// GetInfo reads p's entry, owner, group and change time.
func (h *Host) GetInfo(p string) (Info, error) {
	p = h.Expand(p)
	if h.fs == nil {
		return Info{}, ErrNoSFTP
	}
	info, err := h.fs.Lstat(p)
	if err != nil {
		return Info{}, describe(err, p)
	}
	out := Info{Entry: h.entryOf(path.Dir(p), info)}
	out.Entry.Dir = path.Dir(p)
	if o, ok := h.fs.(ownerTeller); ok {
		if owner, group, _, changed, ok := o.owner(info); ok {
			out.Owner, out.Group, out.Changed = owner, group, changed
		}
	} else if text, err := h.run(nil, "sh -c "+quote(statScript)+" sh "+quote(p)); err == nil {
		if got := lines(text); len(got) == 3 {
			out.Owner, out.Group = got[0], got[1]
			out.Changed, _ = strconv.ParseInt(got[2], 10, 64)
		}
	}
	return out, nil
}

// Count adds up the bytes and items below folder p (links not followed, hidden items included),
// calling progress with the totals so far after each folder read.
func (h *Host) Count(ctx context.Context, p string, progress func(size, items int64)) (int64, int64, error) {
	var size, items int64
	err := h.walk(ctx, h.Expand(p), true, func(_ string, entries []os.FileInfo) bool {
		for _, e := range entries {
			items++
			if !e.IsDir() {
				size += e.Size()
			}
		}
		progress(size, items)
		return true
	})
	return size, items, err
}

// ErrLimit is a search that found as many items as it may.
var ErrLimit = errors.New("the search found as many items as it shows")

// Search finds the items below folder p whose names hold query (see the notes), handing them to
// found a folder at a time with their folder set, along with how many folders were read; it stops
// with ErrLimit after limit items, or when found returns false.
func (h *Host) Search(ctx context.Context, p, query string, hidden bool, limit int,
	found func(entries []Entry, searched int64) bool) error {
	want := fold(query)
	if want == "" {
		return errors.New("nothing to search for")
	}
	var total int
	var searched int64
	limited := false
	err := h.walk(ctx, h.Expand(p), hidden, func(dir string, infos []os.FileInfo) bool {
		searched++
		var got []Entry
		for _, info := range infos {
			if !hidden && strings.HasPrefix(info.Name(), ".") || !strings.Contains(fold(info.Name()), want) {
				continue
			}
			e := h.entryOf(dir, info)
			e.Dir = dir
			got = append(got, e)
			if total+len(got) == limit {
				limited = true
				break
			}
		}
		total += len(got)
		return found(got, searched) && !limited
	})
	if limited {
		return ErrLimit
	}
	return err
}

// fold is s as names are compared: composed and in lower case.
func fold(s string) string {
	return strings.ToLower(norm.NFC.String(strings.TrimSpace(s)))
}
