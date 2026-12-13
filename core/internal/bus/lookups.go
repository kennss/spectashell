// lookups.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-12-13
//
// Purpose: what the file manager reads of a host besides its folders (Docs/design/03-FILES.md §2):
// GetInfo answered with Info as a folder's count grows, SearchFiles with Found as items are found,
// ListPlaces with Places, MakeThumbnail with Thumbnail, ReadFile with FileText and WriteFile with
// FileWritten (the text viewer); the work is core/internal/files'.
//
// Notes:
// - A count and a search send what they have every `every` (sdfile streams its search every
//   0.25 s), and once more at their end with done; CancelFileOp stops them by their request id
//   (folders.go), and the last message says done all the same.
// - A search stops at `searchLimit` items (sdfile's SEARCH_LIMIT, 5,000; no reason for the
//   number is recorded there).
// - Thumbnails are made at most `thumbnailsAtOnce` at a time per core: each is a command on an
//   exec channel of the host's connection, which OpenSSH allows 10 of at once (MaxSessions),
//   shared with the terminals and the file manager's own.

//go:build unix

package bus

import (
	"context"
	"errors"
	"time"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/files"
)

const (
	every            = 250 * time.Millisecond
	searchLimit      = 5000
	thumbnailsAtOnce = 3
	thumbnailTimeout = 30 * time.Second
)

func (c *Core) onGetInfo(g *cpb.GetInfo) {
	id := g.GetRequestId()
	ctx, ok := c.startRequest(id)
	send := func(info *cpb.Info) {
		info.RequestId = id
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Info{Info: info}})
	}
	if !ok {
		send(&cpb.Info{Done: true, Error: "a request with this id is running"})
		return
	}
	go func() {
		defer c.endRequest(id)
		h, release, err := c.filesOn(ctx, g.GetDestination(), 0, true)
		if err != nil {
			send(&cpb.Info{Done: true, Error: openFailure(err)})
			return
		}
		defer release()
		info, err := h.GetInfo(g.GetPath())
		if err != nil {
			send(&cpb.Info{Done: true, Error: err.Error()})
			return
		}
		answer := &cpb.Info{Entry: entryMessage(info.Entry), Owner: info.Owner, Group: info.Group, Changed: info.Changed}
		if !info.Entry.Folder || info.Entry.Link {
			answer.Size, answer.Done = info.Entry.Size, true
			send(answer)
			return
		}
		send(answer)
		last := time.Now()
		size, items, err := h.Count(ctx, info.Entry.Dir+"/"+info.Entry.Name, func(size, items int64) {
			if time.Since(last) >= every {
				last = time.Now()
				send(&cpb.Info{Entry: answer.Entry, Owner: answer.Owner, Group: answer.Group, Changed: answer.Changed,
					Size: size, Items: items})
			}
		})
		answer.Size, answer.Items, answer.Done = size, items, true
		if err != nil && ctx.Err() == nil {
			answer.Error = err.Error()
		}
		send(answer)
	}()
}

func (c *Core) onSearchFiles(s *cpb.SearchFiles) {
	id := s.GetRequestId()
	ctx, ok := c.startRequest(id)
	send := func(f *cpb.Found) {
		f.RequestId = id
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Found{Found: f}})
	}
	if !ok {
		send(&cpb.Found{Done: true, Error: "a request with this id is running"})
		return
	}
	go func() {
		defer c.endRequest(id)
		h, release, err := c.filesOn(ctx, s.GetDestination(), 0, true)
		if err != nil {
			send(&cpb.Found{Done: true, Error: openFailure(err)})
			return
		}
		defer release()
		var waiting []*cpb.FileEntry
		var searched int64
		last := time.Now()
		err = h.Search(ctx, s.GetPath(), s.GetQuery(), s.GetHidden(), searchLimit, func(entries []files.Entry, n int64) bool {
			for _, e := range entries {
				waiting = append(waiting, entryMessage(e))
			}
			searched = n
			if time.Since(last) >= every {
				last = time.Now()
				send(&cpb.Found{Entries: waiting, Searched: searched})
				waiting = nil
			}
			return true
		})
		end := &cpb.Found{Entries: waiting, Searched: searched, Done: true, Limited: errors.Is(err, files.ErrLimit)}
		if err != nil && !end.Limited && ctx.Err() == nil {
			end.Error = err.Error()
		}
		send(end)
	}()
}

func (c *Core) onListPlaces(l *cpb.ListPlaces) {
	answer := &cpb.Places{RequestId: l.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Places{Places: answer}}) }()
	h, release, err := c.filesOn(c.ctx, l.GetDestination(), 0, true)
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	answer.Home = h.Home
	places, disks, err := h.Places()
	if err != nil {
		answer.Error = err.Error()
		return
	}
	for _, p := range places {
		answer.Places = append(answer.Places, placeMessage(p))
	}
	for _, d := range disks {
		answer.Disks = append(answer.Disks, placeMessage(d))
	}
	if trash, records, err := h.TrashFolder(); err == nil {
		answer.Trash, answer.TrashRecords = trash, records
	}
}

func placeMessage(p files.Place) *cpb.Place {
	kinds := map[files.PlaceKind]cpb.Place_Kind{files.PlaceHome: cpb.Place_KIND_HOME, files.PlaceDesktop: cpb.Place_KIND_DESKTOP,
		files.PlaceDocuments: cpb.Place_KIND_DOCUMENTS, files.PlaceDownloads: cpb.Place_KIND_DOWNLOADS,
		files.PlaceComfyUI: cpb.Place_KIND_COMFYUI, files.PlaceComputer: cpb.Place_KIND_COMPUTER,
		files.PlaceDisk: cpb.Place_KIND_DISK, files.PlaceNetwork: cpb.Place_KIND_NETWORK}
	return &cpb.Place{Kind: kinds[p.Kind], Name: p.Name, Path: p.Path}
}

func (c *Core) onMakeThumbnail(m *cpb.MakeThumbnail) {
	answer := &cpb.Thumbnail{RequestId: m.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Thumbnail{Thumbnail: answer}}) }()
	ctx, cancel := context.WithTimeout(c.ctx, thumbnailTimeout)
	defer cancel()
	select {
	case c.thumbnailSlots <- struct{}{}:
		defer func() { <-c.thumbnailSlots }()
	case <-ctx.Done():
		answer.Error = "the host took too long"
		return
	}
	h, release, err := c.filesOn(ctx, m.GetDestination(), 0, true)
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	data, whole, err := h.Thumbnail(ctx, m.GetPath(), int(m.GetPixels()))
	if err != nil {
		answer.Error = err.Error()
		return
	}
	answer.Data, answer.WholeFile = data, whole
}

func (c *Core) onReadFile(r *cpb.ReadFile) {
	answer := &cpb.FileText{RequestId: r.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_FileText{FileText: answer}}) }()
	h, release, err := c.filesOn(c.ctx, r.GetDestination(), 0, true)
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	part, err := h.Read(r.GetPath(), r.GetOffset(), r.GetLimit())
	if err != nil {
		answer.Error = err.Error()
		return
	}
	answer.Data, answer.Offset, answer.Size, answer.Modified, answer.Text = part.Data, part.Offset, part.Size,
		part.Modified, part.Text
}

func (c *Core) onWriteFile(w *cpb.WriteFile) {
	answer := &cpb.FileWritten{RequestId: w.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_FileWritten{FileWritten: answer}}) }()
	h, release, err := c.filesOn(c.ctx, w.GetDestination(), 0, true)
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	saved, err := h.Write(w.GetPath(), w.GetData(), w.GetExpectedSize(), w.GetExpectedModified(), w.GetExpectedDigest(),
		w.GetForce())
	if err != nil {
		answer.Error = err.Error()
		return
	}
	answer.Size, answer.Modified, answer.Digest, answer.Changed = saved.Size, saved.Modified, saved.Digest, saved.Changed
}
