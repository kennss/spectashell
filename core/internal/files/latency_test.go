// latency_test.go
// Author: Kennt Kim
// Created: 2026-12-05 · Last updated: 2026-12-13
//
// Purpose: transfers to and from a host over a link with a long round trip, as an iPhone on a
// cellular network reaches a computer at home: an upload, a download, and copies between the device
// and a host and between two hosts each keep many of SFTP's blocks in flight, rather than waiting a
// round trip for each.
//
// Notes:
// - The link holds every byte for oneWay in each direction and limits nothing else, so a transfer
//   that waits for each 32 KB block takes at least a round trip per block: 64 for 2 MiB. One that
//   keeps blocks in flight takes a few, and the requests around it (open, stat, close, rename) a
//   few more. The limit, 32 round trips, is half of what waiting would take at the least, so it
//   fails without pipelining whatever the machine, and leaves room for a slow one with it.

//go:build unix

package files

import (
	"bytes"
	"context"
	"io"
	"net"
	"os"
	"path/filepath"
	"testing"
	"time"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/spectashell/core/internal/sshtest"
)

// slowHost is a host with SFTP whose home is home, over a link that holds each byte oneWay in each
// direction.
func slowHost(t *testing.T, home string, oneWay time.Duration) *Host {
	t.Helper()
	s := (&sshtest.Server{Password: "pw", Home: home, SFTP: true}).Start(t)
	raw, err := net.Dial("tcp", s.Addr)
	if err != nil {
		t.Fatal(err)
	}
	near, far := net.Pipe()
	go delay(raw, far, oneWay) // the client's bytes to the server
	go delay(far, raw, oneWay) // the server's to the client
	t.Cleanup(func() { near.Close(); far.Close(); raw.Close() })
	c, chans, reqs, err := ssh.NewClientConn(near, s.Addr, &ssh.ClientConfig{User: "u",
		Auth: []ssh.AuthMethod{ssh.Password("pw")}, HostKeyCallback: ssh.InsecureIgnoreHostKey()})
	if err != nil {
		t.Fatal(err)
	}
	conn := ssh.NewClient(c, chans, reqs)
	t.Cleanup(func() { conn.Close() })
	h, err := Open(conn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(h.Close)
	return h
}

// delay writes to dst what it reads from src, each block oneWay after it was read and in order,
// and closes dst when src ends.
func delay(dst io.WriteCloser, src io.Reader, oneWay time.Duration) {
	type block struct {
		b  []byte
		at time.Time
	}
	blocks := make(chan block, 1<<16)
	go func() {
		defer close(blocks)
		for {
			b := make([]byte, 32<<10)
			n, err := src.Read(b)
			if n > 0 {
				blocks <- block{b[:n], time.Now().Add(oneWay)}
			}
			if err != nil {
				return
			}
		}
	}()
	defer dst.Close()
	for blk := range blocks {
		time.Sleep(time.Until(blk.at))
		if _, err := dst.Write(blk.b); err != nil {
			for range blocks {
			}
			return
		}
	}
}

func TestTransfersOverALongRoundTripKeepManyBlocksInFlight(t *testing.T) {
	const oneWay = 25 * time.Millisecond
	const roundTrips = 32
	limit := roundTrips * 2 * oneWay
	data := bytes.Repeat([]byte("0123456789abcdef"), (2<<20)/16) // 64 of SFTP's 32 KB blocks
	hostHome, otherHome, deviceHome := t.TempDir(), t.TempDir(), t.TempDir()
	host, other, device := slowHost(t, hostHome, oneWay), slowHost(t, otherHome, oneWay), bareDevice(t, deviceHome)
	ctx := context.Background()
	timed := func(what string, transfer func() error, landed string) {
		t.Helper()
		start := time.Now()
		if err := transfer(); err != nil {
			t.Fatalf("%s: %v", what, err)
		}
		took := time.Since(start)
		t.Logf("%s: %v", what, took.Round(time.Millisecond))
		if took > limit {
			t.Errorf("%s took %v at a %v round trip: more than %d round trips", what, took.Round(time.Millisecond),
				2*oneWay, roundTrips)
		}
		if landed != "" {
			if got, err := os.ReadFile(landed); err != nil || !bytes.Equal(got, data) {
				t.Fatalf("%s: %s holds %d bytes, %v", what, landed, len(got), err)
			}
		}
	}

	timed("an upload", func() error {
		_, err := host.Upload(ctx, host.Downloads, "model.bin", bytes.NewReader(data), nil)
		return err
	}, filepath.Join(hostHome, "Downloads", "model.bin"))

	var got bytes.Buffer
	timed("a download", func() error {
		return host.Download(ctx, filepath.Join(hostHome, "Downloads", "model.bin"), &got, func(int64, int64) {})
	}, "")
	if !bytes.Equal(got.Bytes(), data) {
		t.Fatalf("a download: %d bytes", got.Len())
	}

	write(t, filepath.Join(deviceHome, "weights.bin"), string(data))
	timed("a copy to the host", func() error {
		_, err := Between(ctx, device, []string{"~/weights.bin"}, host, "~", KeepBoth, nil, nil)
		return err
	}, filepath.Join(hostHome, "weights.bin"))

	timed("a copy from the host", func() error {
		_, err := Between(ctx, host, []string{"~/Downloads/model.bin"}, device, "~", KeepBoth, nil, nil)
		return err
	}, filepath.Join(deviceHome, "model.bin"))

	timed("a copy between two hosts", func() error {
		_, err := Between(ctx, host, []string{"~/weights.bin"}, other, "~", KeepBoth, nil, nil)
		return err
	}, filepath.Join(otherHome, "weights.bin"))
}
