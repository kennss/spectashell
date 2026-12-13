// files.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: files between this device and a host (Docs/design/03-FILES.md §1, 03-FILES.md §2) —
// Upload into the user's Downloads there (a terminal's) or a folder the file manager names,
// Download to a file the app names, CancelTransfer, and FindRemotePaths for the paths a pane
// underlines — over the connection the terminal uses, or the file manager's to the host
// (core/internal/files).
//
// Notes:
// - A transfer runs on a goroutine of its own and reports Transfer: RUNNING at most every
//   progressEvery, then DONE, FAILED or CANCELLED once. It connects when the terminal's
//   connection is gone (a keeper's pane while it reconnects), asking what a connection asks, in
//   the terminal's name.
// - FindRemotePaths never connects: a pane asks while the pointer moves over its text, and a login
//   must not start from that. Without the connection it answers that nothing was found.
// - A connection's files (its SFTP session and the user's folders) are opened once and kept while
//   the connection lasts (fileHosts).
// - A download is written beside its place and renamed into it, so the app never opens half a
//   file.
// - This device's own files (Destination.this_device) are a Host made once from Start's folders
//   (files.Device), with nothing to connect or release (03-FILES.md §2.1).

//go:build unix

package bus

import (
	"context"
	"errors"
	"os"
	"sync"
	"time"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/files"
	"github.com/kennss/spectashell/core/internal/sshc"
)

// progressEvery is how often a running transfer reports.
const progressEvery = 250 * time.Millisecond

// errNotConnected answers what is asked of a terminal's host while it has no connection.
var errNotConnected = errors.New("not connected to the host")

// fileHost is a connection's files, opened once.
type fileHost struct {
	once sync.Once
	h    *files.Host
	err  error
}

// filesOn is the files of a host, over its connection — made when dial is set and there is none —
// and the release of that connection: terminal id's host when id is not 0 (its questions asked in
// its name), else d's (the file manager's, its questions asked of no terminal).
func (c *Core) filesOn(ctx context.Context, d *cpb.Destination, id uint64, dial bool) (*files.Host, func(), error) {
	c.mu.Lock()
	start := c.start
	if id != 0 {
		d = c.hostOf[id]
	}
	c.mu.Unlock()
	if d == nil || start == nil {
		return nil, nil, errors.New("the terminal is not on a host")
	}
	if d.GetThisDevice() {
		h, err := c.device(start)
		return h, func() {}, err
	}
	client, release, err := c.clientOn(ctx, start, d, id, dial)
	if err != nil {
		return nil, nil, err
	}
	c.mu.Lock()
	fh := c.fileHosts[client]
	if fh == nil {
		fh = &fileHost{}
		c.fileHosts[client] = fh
		go func() {
			<-client.Done()
			c.mu.Lock()
			delete(c.fileHosts, client)
			c.mu.Unlock()
			if fh.h != nil {
				fh.h.Close()
			}
		}()
	}
	c.mu.Unlock()
	fh.once.Do(func() { fh.h, fh.err = files.Open(client.Client) })
	if fh.err != nil {
		release()
		return nil, nil, fh.err
	}
	return fh.h, release, nil
}

// clientOn is a connection to d's host — the pool's, else a new one when dial, asking what a login
// asks for terminal id (0: none) — and its release.
func (c *Core) clientOn(ctx context.Context, start *cpb.Start, d *cpb.Destination, id uint64,
	dial bool) (*sshc.Client, func(), error) {
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump(), ForwardAgent: d.GetForwardAgent()}, c.routeEnv(start))
	if err != nil {
		return nil, nil, err
	}
	asker := &asker{c: c, terminal: id}
	dialer := c.dialer(start)
	return c.pool.Get(ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		if !dial {
			return nil, errNotConnected
		}
		client, err := dialer.Dial(ctx, hops, asker)
		if err == nil {
			c.offerDeviceKey(ctx, asker, client, start, sshc.RouteKey(hops))
		}
		return client, err
	})
}

// device is this device's own files, opened once from start's folders.
func (c *Core) device(start *cpb.Start) (*files.Host, error) {
	c.deviceFiles.once.Do(func() {
		if start.GetDeviceHome() == "" {
			c.deviceFiles.err = errors.New("this device's files are not offered")
			return
		}
		c.deviceFiles.h, c.deviceFiles.err = files.Device(start.GetDeviceHome(), start.GetDeviceDownloads(),
			start.GetDeviceTrash())
	})
	return c.deviceFiles.h, c.deviceFiles.err
}

// transfer starts a transfer's goroutine: run does the work, reporting its bytes with progress,
// and returns the remote path made (uploads) and its error.
func (c *Core) transfer(id uint64, run func(ctx context.Context, progress func(done, total int64)) (string, error)) {
	ctx, cancel := context.WithCancel(c.ctx)
	c.mu.Lock()
	if _, taken := c.transfers[id]; taken || id == 0 {
		c.mu.Unlock()
		cancel()
		c.log(cpb.Log_LEVEL_ERROR, "a transfer id is zero or in use")
		return
	}
	c.transfers[id] = cancel
	c.mu.Unlock()
	go func() {
		defer func() {
			c.mu.Lock()
			delete(c.transfers, id)
			c.mu.Unlock()
			cancel()
		}()
		var last time.Time
		var done, total int64
		progress := func(d, t int64) {
			done, total = d, t
			if now := time.Now(); now.Sub(last) >= progressEvery {
				last = now
				c.sendTransfer(&cpb.Transfer{TransferId: id, State: cpb.Transfer_STATE_RUNNING, DoneBytes: d, TotalBytes: t})
			}
		}
		remote, err := run(ctx, progress)
		end := &cpb.Transfer{TransferId: id, State: cpb.Transfer_STATE_DONE, DoneBytes: done, TotalBytes: total,
			RemotePath: remote}
		switch {
		case err == nil:
		case ctx.Err() != nil && c.ctx.Err() == nil:
			end.State = cpb.Transfer_STATE_CANCELLED
		default:
			end.State, end.Error = cpb.Transfer_STATE_FAILED, openFailure(err)
		}
		c.sendTransfer(end)
	}()
}

func (c *Core) sendTransfer(t *cpb.Transfer) {
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Transfer{Transfer: t}})
}

func (c *Core) onUpload(u *cpb.Upload) {
	c.transfer(u.GetTransferId(), func(ctx context.Context, progress func(int64, int64)) (string, error) {
		f, err := os.Open(u.GetLocalPath())
		if err != nil {
			return "", err
		}
		defer f.Close()
		var size int64
		if fi, err := f.Stat(); err == nil {
			size = fi.Size()
		}
		progress(0, size)
		h, release, err := c.filesOn(ctx, u.GetDestination(), u.GetTerminalId(), true)
		if err != nil {
			return "", err
		}
		defer release()
		dir := h.Downloads
		if u.GetDirectory() != "" {
			dir = h.Expand(u.GetDirectory())
		}
		return h.Upload(ctx, dir, u.GetName(), f, func(n int64) { progress(n, size) })
	})
}

func (c *Core) onDownload(d *cpb.Download) {
	c.transfer(d.GetTransferId(), func(ctx context.Context, progress func(int64, int64)) (string, error) {
		h, release, err := c.filesOn(ctx, d.GetDestination(), d.GetTerminalId(), true)
		if err != nil {
			return "", err
		}
		defer release()
		local := d.GetLocalPath()
		tmp := local + ".sdterm-part"
		f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
		if err != nil {
			return "", err
		}
		err = h.Download(ctx, d.GetRemotePath(), f, progress)
		if cerr := f.Close(); err == nil {
			err = cerr
		}
		if err == nil {
			err = os.Rename(tmp, local)
		}
		if err != nil {
			os.Remove(tmp)
		}
		return "", err
	})
}

func (c *Core) onCancelTransfer(t *cpb.CancelTransfer) {
	c.mu.Lock()
	cancel := c.transfers[t.GetTransferId()]
	c.mu.Unlock()
	if cancel != nil {
		cancel()
	}
}

func (c *Core) onFindRemotePaths(f *cpb.FindRemotePaths) {
	answer := &cpb.RemotePaths{RequestId: f.GetRequestId(), Paths: make([]string, len(f.GetPaths()))}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_RemotePaths{RemotePaths: answer}}) }()
	h, release, err := c.filesOn(c.ctx, nil, f.GetTerminalId(), false)
	if err != nil {
		return
	}
	defer release()
	answer.Paths = h.Resolve(f.GetDirectory(), f.GetPaths())
}
