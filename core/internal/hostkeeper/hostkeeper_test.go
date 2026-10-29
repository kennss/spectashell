// hostkeeper_test.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-10-29
//
// Purpose: the keeper program's commands on a host when the program is gone from it (hostkeeper.go),
// over SSH to the test server, whose commands run on this machine: each command says so in its own
// words (GoneError), puts the program back once (Program.Restore) and runs again; an attach that
// fails after that lets go of the connection once. And which build a program's path is (BuildOf).

//go:build unix

package hostkeeper

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/kennss/sdTerm/core/internal/sshc"
	"github.com/kennss/sdTerm/core/internal/sshtest"
)

type trustAll struct{}

func (trustAll) TrustHostKey(context.Context, sshc.KeyQuestion) (bool, error) { return true, nil }
func (trustAll) Secret(context.Context, string, sshc.Secret) (string, error)  { return "pw", nil }
func (trustAll) SignWithDeviceKey(context.Context, string, []byte) ([]byte, error) {
	return nil, sshc.ErrCancelled
}
func (trustAll) SignForwarded(context.Context, string, []byte, string) ([]byte, error) {
	return nil, sshc.ErrCancelled
}

// The Mac's MacbookPro pane, 2026-10-25: an iPad's install removed the folder of the Mac app's
// build, and the Mac's next attach failed with "sdterm-keeper: No such file or directory".
func TestACommandFindingItsProgramGonePutsItBackAndRunsAgain(t *testing.T) {
	runtimeDir, err := os.MkdirTemp("/tmp", "hk")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(runtimeDir) })
	os.Chmod(runtimeDir, 0o700)
	s := (&sshtest.Server{Password: "pw", Env: []string{"SDTERM_RUNTIME_DIR=" + runtimeDir}}).Start(t)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	client, err := (&sshc.Dialer{KnownHosts: &sshc.KnownHosts{}}).Dial(ctx, []sshc.Hop{{Name: "test",
		Host: "127.0.0.1", Port: s.Port(), User: "u", KnownHostsAddress: s.Addr, KnownHostsName: s.Addr}}, trustAll{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(client.Close)

	built := filepath.Join(t.TempDir(), "sdterm-keeper")
	if out, err := exec.Command("go", "build", "-ldflags", "-X main.build=hb", "-o", built,
		"../../cmd/sdterm-keeper").CombinedOutput(); err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}
	raw, err := os.ReadFile(built)
	if err != nil {
		t.Fatal(err)
	}
	folder := filepath.Join(Programs(s.Home), "hb")
	var restored atomic.Int32
	p := Program{Build: "hb", Restore: func() error {
		restored.Add(1)
		if err := os.MkdirAll(folder, 0o700); err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(folder, "sdterm-keeper"), raw, 0o700)
	}}

	// Not put back, a command says the program is gone, in words of its own.
	var gone *GoneError
	if _, err := List(client, Program{Build: "hb"}); !errors.As(err, &gone) || gone.Build != "hb" {
		t.Fatalf("List without the program: %v", err)
	}
	// Put back, it lists.
	if listed, err := List(client, p); err != nil || listed.Boot == "" || restored.Load() != 1 {
		t.Fatalf("List: %+v %v, restored %d times", listed, err, restored.Load())
	}
	// Gone again: an attach puts it back and runs, failing as the program does (no such keeper),
	// and lets go of the connection once.
	if err := os.RemoveAll(folder); err != nil {
		t.Fatal(err)
	}
	var released atomic.Int32
	_, err = Attach(client, p, "0123456789abcdef", func() { released.Add(1) }, nil)
	if err == nil || errors.As(err, &gone) || restored.Load() != 2 || released.Load() != 1 {
		t.Fatalf("Attach: %v, restored %d times, released %d times", err, restored.Load(), released.Load())
	}
	if !strings.Contains(err.Error(), "sdterm-keeper attach") {
		t.Fatalf("Attach failed with %q, not the program's words", err)
	}
	// Present, nothing is put back.
	if _, err := List(client, p); err != nil || restored.Load() != 2 {
		t.Fatalf("List: %v, restored %d times", err, restored.Load())
	}
}

func TestBuildOf(t *testing.T) {
	home := "/home/u"
	for path, want := range map[string]string{
		"/home/u/.local/share/sdterm/0.1.0+1.7c72/sdterm-keeper":           "0.1.0+1.7c72",
		"/home/u/.local/share/sdterm/0.1.0+1.7c72/sdterm-keeper (deleted)": "0.1.0+1.7c72",
		"/home/u/.local/share/sdterm/current/sdterm-keeper":                "current",
		"/home/u/.local/share/sdterm/sdterm-keeper":                        "",
		"/home/u/.local/share/sdtermx/b/sdterm-keeper":                     "",
		"/Applications/SpectaShell.app/Contents/Helpers/sdterm-keeper":     "",
		"/home/u/.local/share/sdterm/a b/sdterm-keeper":                    "",
		"": "",
	} {
		if got := BuildOf(home, path); got != want {
			t.Errorf("BuildOf(%q) = %q, want %q", path, got, want)
		}
	}
}
