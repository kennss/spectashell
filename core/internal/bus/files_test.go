// files_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: files between the app and a terminal's host (files.go), driven as the app drives them:
// a file uploaded into the host's Downloads over the terminal's connection, asking nothing more; the
// path it printed found on the host and a path that names nothing not; the file downloaded back
// whole; a transfer for a terminal on no host failing, and paths asked of one answered empty.

//go:build unix

package bus

import (
	"os"
	"path/filepath"
	"testing"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// transferEnd waits for transfer id's end.
func (a *app) transferEnd(id uint64) *cpb.Transfer {
	a.t.Helper()
	return a.find("the end of a transfer", func(m *cpb.CoreToApp) bool {
		t := m.GetTransfer()
		return t.GetTransferId() == id && t.GetState() != cpb.Transfer_STATE_RUNNING
	}).GetTransfer()
}

func TestFilesGoToAndComeFromATerminalsHost(t *testing.T) {
	box := (&sshtest.Server{Password: "pw", SFTP: true, Home: t.TempDir()}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	a.send(openHost(1, "box"))
	a.answer(a.question(1, "the host key question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key question").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	a.find("Opened", func(m *cpb.CoreToApp) bool { return m.GetOpened().GetTerminalId() == 1 })
	asked := a.countQuestions()

	local := filepath.Join(t.TempDir(), "Screenshot 1.png")
	os.WriteFile(local, []byte("pixels"), 0o600)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Upload{Upload: &cpb.Upload{TransferId: 7, TerminalId: 1,
		LocalPath: local, Name: "Screenshot 1.png"}}})
	up := a.transferEnd(7)
	want := filepath.Join(box.Home, "Downloads", "Screenshot 1.png")
	if up.GetState() != cpb.Transfer_STATE_DONE || up.GetRemotePath() != want || up.GetTotalBytes() != 6 {
		t.Fatalf("upload ended %v", up)
	}
	if b, _ := os.ReadFile(want); string(b) != "pixels" {
		t.Fatalf("the host holds %q", b)
	}
	if a.countQuestions() != asked {
		t.Fatal("the upload asked something: the terminal's connection was not used")
	}

	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FindRemotePaths{FindRemotePaths: &cpb.FindRemotePaths{RequestId: 3,
		TerminalId: 1, Directory: box.Home, Paths: []string{"Downloads/Screenshot 1.png", "numpy.ndarray"}}}})
	found := a.find("RemotePaths", func(m *cpb.CoreToApp) bool { return m.GetRemotePaths().GetRequestId() == 3 }).GetRemotePaths()
	if got := found.GetPaths(); len(got) != 2 || got[0] != want || got[1] != "" {
		t.Fatalf("paths %q", got)
	}

	back := filepath.Join(t.TempDir(), "back.png")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Download{Download: &cpb.Download{TransferId: 8, TerminalId: 1,
		RemotePath: want, LocalPath: back}}})
	if down := a.transferEnd(8); down.GetState() != cpb.Transfer_STATE_DONE {
		t.Fatalf("download ended %v", down)
	}
	if b, _ := os.ReadFile(back); string(b) != "pixels" {
		t.Fatalf("downloaded %q", b)
	}

	// A terminal on no host: the transfer fails and paths are answered empty.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Upload{Upload: &cpb.Upload{TransferId: 9, TerminalId: 42,
		LocalPath: local, Name: "x"}}})
	if end := a.transferEnd(9); end.GetState() != cpb.Transfer_STATE_FAILED || end.GetError() == "" {
		t.Fatalf("an upload to no host ended %v", end)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FindRemotePaths{FindRemotePaths: &cpb.FindRemotePaths{RequestId: 4,
		TerminalId: 42, Paths: []string{"/etc"}}}})
	if got := a.find("RemotePaths", func(m *cpb.CoreToApp) bool { return m.GetRemotePaths().GetRequestId() == 4 }).
		GetRemotePaths().GetPaths(); len(got) != 1 || got[0] != "" {
		t.Fatalf("paths of no host %q", got)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Close{Close: &pb.TerminalClose{TerminalId: 1}}})
}
