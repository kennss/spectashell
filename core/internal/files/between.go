// between.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: items copied from one place to another, each a host or this device
// (Docs/design/03-FILES.md §2.1): what a drag from one pane of the file manager to the other does.
//
// Notes:
// - Between two places items are copied, never moved: the originals stay (the Finder's rule across
//   disks, Termius's between its panes), so an undo takes the copies to the Trash of the place they
//   went to and nothing else.
// - Each file is read from the first place and written to the second as it comes, never kept on
//   the device between, so a model of gigabytes goes from one host to another without its disk.
// - An item arrives under a hidden name beside its place (".<name>.sdterm-part") and is renamed
//   into it once whole, as an upload is; a stop or a failure removes what was written. A name
//   taken there does what the change says, as any copy (manage.go): Replace puts the item there in
//   that place's Trash first, and puts it back when the copy then fails.
// - The bytes to copy are counted first, the regular files' (Get Info's walk, links not followed),
//   so the progress says how far the whole copy is.

//go:build unix

package files

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path"
)

// Progress hears how far a copy between places is: the bytes copied of those counted, and the
// item on its way.
type Progress func(done, total int64, name string)

// Between copies paths of from into folder dir of to; a name taken there does what conflict says
// (asking through ask). What was copied before a failure or a stop stays, and is returned.
func Between(ctx context.Context, from *Host, paths []string, to *Host, dir string, conflict Conflict, ask Asker,
	progress Progress) ([]Change, error) {
	if from.fs == nil || to.fs == nil {
		return nil, ErrNoSFTP
	}
	dir = to.Expand(dir)
	if st, err := to.fs.Stat(dir); err != nil {
		return nil, describe(err, dir)
	} else if !st.IsDir() {
		return nil, fmt.Errorf("%s is not a folder", dir)
	}
	srcs := make([]string, len(paths))
	var total int64
	for i, p := range paths {
		srcs[i] = from.Expand(p)
		info, err := from.fs.Lstat(srcs[i])
		if err != nil {
			return nil, describe(err, srcs[i])
		}
		switch {
		case info.IsDir():
			err := from.walk(ctx, srcs[i], true, func(_ string, entries []os.FileInfo) bool {
				for _, e := range entries {
					if e.Mode().IsRegular() {
						total += e.Size()
					}
				}
				return true
			})
			if err != nil {
				return nil, err
			}
		case info.Mode().IsRegular():
			total += info.Size()
		}
	}
	r := &resolver{conflict: conflict, ask: ask}
	var done int64
	var changes []Change
	for i, src := range srcs {
		name := path.Base(src)
		target := path.Join(dir, name)
		replaced := ""
		if to.exists(target) {
			choice, err := r.decide(ctx, Taken{Incoming: from.entry(src), Existing: to.entry(target), Folder: dir,
				Remaining: len(srcs) - i - 1})
			if err != nil {
				return changes, err
			}
			switch choice {
			case ChooseSkip:
				continue
			case ChooseKeepBoth:
				target = to.freeName(dir, name)
			case ChooseReplace:
				if replaced, err = to.trashFor(ctx, target, ""); err != nil {
					return changes, err
				}
			default:
				return changes, ErrStopped
			}
		}
		stage := to.freeName(dir, "."+name+".sdterm-part")
		report := func(n int64) {
			if progress != nil {
				progress(n, total, name)
			}
		}
		err := copyItem(ctx, from.fs, src, to.fs, stage, &done, report)
		final := ""
		if err == nil {
			final, err = to.settle(stage, target)
		}
		if err != nil {
			_ = to.removeTree(context.Background(), stage)
			if replaced != "" {
				to.putBackOne(replaced, target)
			}
			if ctx.Err() != nil {
				return changes, ctx.Err()
			}
			return changes, fmt.Errorf("%s: %w", name, err)
		}
		changes = append(changes, Change{From: src, To: final, Replaced: replaced})
	}
	return changes, nil
}

// settle renames part, an item made whole, to target, or to the next name free beside it when one
// was made there meanwhile; it returns where the item is.
func (h *Host) settle(part, target string) (string, error) {
	to := target
	for {
		err := h.rename(part, to)
		if err == nil {
			return to, nil
		}
		if !h.exists(to) {
			if errors.Is(err, os.ErrNotExist) {
				return "", describe(err, part)
			}
			return "", err
		}
		to = h.freeName(path.Dir(target), path.Base(target))
	}
}
