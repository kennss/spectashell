// folders.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-12-13
//
// Purpose: the file manager's messages (Docs/design/03-FILES.md §2): ListFolder answered with
// Folder, and FileOp — a new folder, a rename, Move to Trash, Put Back, Delete Immediately, Empty
// Trash, a permission change, copies, moves and drops, Compress and Extract — answered with
// FileOpDone, asking NameTaken when a name is taken and the change says to ask, and stopped by
// CancelFileOp; the work is core/internal/files'.
//
// Notes:
// - Each runs on a goroutine of its own over the host's connection from the pool, connecting when
//   there is none and asking what a connection asks of no terminal (Question.terminal_id 0). A
//   folder shown is asked again every few seconds, which also keeps that connection from closing.
// - A request's id is the app's, shared by FileOp, GetInfo and SearchFiles (lookups.go), all of
//   which CancelFileOp stops; one in use is refused, so a stop always names one request.
// - A change waiting on NameTaken waits until the app answers or stops it: the user may be away.
// - A copy to another place (FileOp.to, 03-FILES.md §2.1) reads from destination's files and
//   writes to the other's as it goes (files.Between), saying how far every progressEvery
//   (FileOpProgress); between two places items are copied, never moved.

//go:build unix

package bus

import (
	"context"
	"errors"
	"time"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/files"
)

func (c *Core) onListFolder(l *cpb.ListFolder) {
	answer := &cpb.Folder{RequestId: l.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Folder{Folder: answer}}) }()
	h, release, err := c.filesOn(c.ctx, l.GetDestination(), 0, true)
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	answer.Home = h.Home
	listing, err := h.List(l.GetPath(), l.GetUnlessModified())
	answer.Path, answer.Modified, answer.Unchanged, answer.Trash = listing.Dir, listing.Modified, listing.Unchanged,
		listing.Trash
	if err != nil {
		answer.Error = err.Error()
		return
	}
	answer.Entries = make([]*cpb.FileEntry, len(listing.Entries))
	for i, e := range listing.Entries {
		answer.Entries[i] = entryMessage(e)
	}
}

// entryMessage is e as the app reads it.
func entryMessage(e files.Entry) *cpb.FileEntry {
	return &cpb.FileEntry{Name: e.Name, Folder: e.Folder, Link: e.Link, LinkTarget: e.LinkTarget, Broken: e.Broken,
		Size: e.Size, Modified: e.Modified, Mode: e.Mode, Dir: e.Dir, TrashedFrom: e.TrashedFrom, TrashedAt: e.TrashedAt}
}

// startRequest makes request id's context, which CancelFileOp ends; false (and an ended context)
// when the id is 0 or in use.
func (c *Core) startRequest(id uint64) (context.Context, bool) {
	ctx, cancel := context.WithCancel(c.ctx)
	c.mu.Lock()
	defer c.mu.Unlock()
	if _, taken := c.fileOps[id]; taken || id == 0 {
		cancel()
		return ctx, false
	}
	c.fileOps[id] = cancel
	return ctx, true
}

// endRequest lets go of request id.
func (c *Core) endRequest(id uint64) {
	c.mu.Lock()
	cancel := c.fileOps[id]
	delete(c.fileOps, id)
	c.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

func (c *Core) onFileOp(op *cpb.FileOp) {
	id := op.GetRequestId()
	ctx, ok := c.startRequest(id)
	if !ok {
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_FileOpDone{FileOpDone: &cpb.FileOpDone{RequestId: id,
			Error: "a request with this id is running"}}})
		return
	}
	go func() {
		done := &cpb.FileOpDone{RequestId: id}
		defer func() {
			c.endRequest(id)
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_FileOpDone{FileOpDone: done}})
		}()
		h, release, err := c.filesOn(ctx, op.GetDestination(), 0, true)
		if err != nil {
			done.Error = openFailure(err)
			return
		}
		defer release()
		var changes []files.Change
		var left int
		if op.GetTo() != nil {
			changes, err = c.copyBetween(ctx, h, op)
		} else {
			changes, left, err = c.change(ctx, h, op)
		}
		done.LinksLeftOut = uint32(left)
		for _, ch := range changes {
			done.Changes = append(done.Changes, &cpb.FileChange{From: ch.From, To: ch.To, Moved: ch.Moved,
				Replaced: ch.Replaced})
		}
		switch {
		case err == nil:
		case errors.Is(err, files.ErrStopped), ctx.Err() != nil && c.ctx.Err() == nil:
			done.Cancelled = true
		default:
			done.Error = err.Error()
		}
	}()
}

// change does op on h: what each item became, the links an archive held pointing outside it, and
// what failed.
func (c *Core) change(ctx context.Context, h *files.Host, op *cpb.FileOp) ([]files.Change, int, error) {
	paths, exact := op.GetPaths(), op.GetExact()
	ask := c.askNameTaken(op.GetRequestId())
	conflict := conflictOf(op.GetConflict())
	one := func() error {
		if len(paths) != 1 {
			return errors.New("one item is named at a time")
		}
		return nil
	}
	switch op.GetKind() {
	case cpb.FileOp_KIND_NEW_FOLDER:
		if err := one(); err != nil {
			return nil, 0, err
		}
		p, err := h.NewFolder(paths[0], op.GetTarget())
		if err != nil {
			return nil, 0, err
		}
		return []files.Change{{To: p}}, 0, nil
	case cpb.FileOp_KIND_RENAME:
		if err := one(); err != nil {
			return nil, 0, err
		}
		from := h.Expand(paths[0])
		p, err := h.Rename(from, op.GetTarget())
		if err != nil {
			return nil, 0, err
		}
		return []files.Change{{From: from, To: p, Moved: true}}, 0, nil
	case cpb.FileOp_KIND_TRASH:
		changes, err := h.Trash(ctx, paths)
		return changes, 0, err
	case cpb.FileOp_KIND_COPY, cpb.FileOp_KIND_MOVE, cpb.FileOp_KIND_PLACE:
		move := op.GetKind() == cpb.FileOp_KIND_MOVE
		if len(exact) > 0 {
			if op.GetKind() == cpb.FileOp_KIND_PLACE {
				return nil, 0, errors.New("a drop goes into a folder, not to exact places")
			}
			changes, err := h.PlaceExact(ctx, paths, exact, move)
			return changes, 0, err
		}
		how := files.Copying
		switch op.GetKind() {
		case cpb.FileOp_KIND_MOVE:
			how = files.Moving
		case cpb.FileOp_KIND_PLACE:
			how = files.Placing
		}
		changes, err := h.Place(ctx, paths, op.GetTarget(), how, conflict, ask)
		return changes, 0, err
	case cpb.FileOp_KIND_PUT_BACK:
		if len(exact) == 0 {
			exact = nil
		}
		changes, err := h.PutBack(ctx, paths, exact, conflict, ask)
		return changes, 0, err
	case cpb.FileOp_KIND_DELETE:
		changes, err := h.Delete(ctx, paths)
		return changes, 0, err
	case cpb.FileOp_KIND_EMPTY_TRASH:
		return nil, 0, h.EmptyTrash(ctx)
	case cpb.FileOp_KIND_SET_MODE:
		if err := one(); err != nil {
			return nil, 0, err
		}
		ch, err := h.SetMode(paths[0], op.GetMode())
		if err != nil {
			return nil, 0, err
		}
		return []files.Change{ch}, 0, nil
	case cpb.FileOp_KIND_COMPRESS:
		ch, err := h.Compress(ctx, paths, op.GetTarget())
		if err != nil {
			return nil, 0, err
		}
		return []files.Change{ch}, 0, nil
	case cpb.FileOp_KIND_EXTRACT:
		if err := one(); err != nil {
			return nil, 0, err
		}
		ch, left, err := h.Extract(ctx, paths[0])
		if err != nil {
			return nil, 0, err
		}
		return []files.Change{ch}, left, nil
	}
	return nil, 0, errors.New("no such change")
}

// copyBetween copies op's items from h into the folder target of op.to, another place.
func (c *Core) copyBetween(ctx context.Context, from *files.Host, op *cpb.FileOp) ([]files.Change, error) {
	switch op.GetKind() {
	case cpb.FileOp_KIND_COPY, cpb.FileOp_KIND_PLACE:
	default:
		return nil, errors.New("between two places items are copied, never moved")
	}
	if len(op.GetExact()) > 0 {
		return nil, errors.New("a copy to another place goes into a folder, not to exact places")
	}
	to, release, err := c.filesOn(ctx, op.GetTo(), 0, true)
	if err != nil {
		return nil, errors.New(openFailure(err))
	}
	defer release()
	var last time.Time
	progress := func(done, total int64, name string) {
		if now := time.Now(); now.Sub(last) >= progressEvery || done == total {
			last = now
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_FileOpProgress{FileOpProgress: &cpb.FileOpProgress{
				RequestId: op.GetRequestId(), DoneBytes: done, TotalBytes: total, Name: name}}})
		}
	}
	return files.Between(ctx, from, op.GetPaths(), to, op.GetTarget(), conflictOf(op.GetConflict()),
		c.askNameTaken(op.GetRequestId()), progress)
}

func conflictOf(c cpb.FileOp_Conflict) files.Conflict {
	switch c {
	case cpb.FileOp_CONFLICT_ASK:
		return files.Ask
	case cpb.FileOp_CONFLICT_REPLACE:
		return files.Replace
	case cpb.FileOp_CONFLICT_SKIP:
		return files.Skip
	}
	return files.KeepBoth
}

// askNameTaken asks the app about a name taken in change id: NameTaken, then the change waits for
// AnswerNameTaken, or for its stop.
func (c *Core) askNameTaken(id uint64) files.Asker {
	return func(ctx context.Context, t files.Taken) (files.Choice, bool, error) {
		answers := make(chan *cpb.AnswerNameTaken, 1)
		c.mu.Lock()
		c.nameTaken[id] = answers
		c.mu.Unlock()
		defer func() {
			c.mu.Lock()
			delete(c.nameTaken, id)
			c.mu.Unlock()
		}()
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_NameTaken{NameTaken: &cpb.NameTaken{RequestId: id,
			Incoming: entryMessage(t.Incoming), Existing: entryMessage(t.Existing), Folder: t.Folder,
			Remaining: uint32(t.Remaining)}}})
		select {
		case a := <-answers:
			switch a.GetChoice() {
			case cpb.AnswerNameTaken_CHOICE_REPLACE:
				return files.ChooseReplace, a.GetForAll(), nil
			case cpb.AnswerNameTaken_CHOICE_KEEP_BOTH:
				return files.ChooseKeepBoth, a.GetForAll(), nil
			case cpb.AnswerNameTaken_CHOICE_SKIP:
				return files.ChooseSkip, a.GetForAll(), nil
			}
			return files.ChooseStop, false, nil
		case <-ctx.Done():
			return files.ChooseStop, false, ctx.Err()
		}
	}
}

func (c *Core) onAnswerNameTaken(a *cpb.AnswerNameTaken) {
	c.mu.Lock()
	answers := c.nameTaken[a.GetRequestId()]
	c.mu.Unlock()
	if answers != nil {
		select {
		case answers <- a:
		default: // answered already
		}
	}
}

func (c *Core) onCancelFileOp(op *cpb.CancelFileOp) {
	c.mu.Lock()
	cancel := c.fileOps[op.GetRequestId()]
	c.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}
