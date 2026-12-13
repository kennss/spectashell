// install_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: putting the keeper on a host (install.go), over SSH to the test server, which runs its
// commands on this machine: the keeper for this system lands in ~/.local/share/spectashell/<build>/
// (on a Mac its app bundle, beside the link spectashell-keeper to its executable), runs as that
// build, and is marked complete; a second Ensure uses it as it is; a build folder
// nothing runs from goes, and one a program runs from stays; a host without gzip is sent the binary as it is; a keeper that
// arrives other than it was sent is neither kept nor run; and a system with no keeper is named in the error.

//go:build unix

package install

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/kennss/spectashell/core/internal/keepertest"
	"github.com/kennss/spectashell/core/internal/sshc"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

// keepers builds the keeper for this machine as build, into a folder as the app carries them.
func keepers(t *testing.T, build string) string { return keepertest.Keepers(t, build) }

type trustAll struct{}

func (trustAll) TrustHostKey(context.Context, sshc.KeyQuestion) (bool, error) { return true, nil }
func (trustAll) Secret(context.Context, string, sshc.Secret) (string, error)  { return "pw", nil }
func (trustAll) SignWithDeviceKey(context.Context, string, []byte) ([]byte, error) {
	return nil, sshc.ErrCancelled
}
func (trustAll) SignForwarded(context.Context, string, []byte, string) ([]byte, error) {
	return nil, sshc.ErrCancelled
}

func connect(t *testing.T, s *sshtest.Server) *sshc.Client {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	c, err := (&sshc.Dialer{KnownHosts: &sshc.KnownHosts{}}).Dial(ctx, []sshc.Hop{{Name: "test", Host: "127.0.0.1",
		Port: s.Port(), User: "u", KnownHostsAddress: s.Addr, KnownHostsName: s.Addr}}, trustAll{})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(c.Close)
	return c
}

func TestEnsureInstallsOnceAndRemovesOldBuilds(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	old := filepath.Join(s.Home, ".local", "share", "spectashell", "old-build")
	os.MkdirAll(old, 0o700)
	os.WriteFile(filepath.Join(old, "spectashell-keeper"), []byte("old"), 0o700)
	dir := keepers(t, "b1")
	c := connect(t, s)

	k, err := Ensure(c, dir, "b1")
	if err != nil {
		t.Fatal(err)
	}
	want := filepath.Join(s.Home, ".local", "share", "spectashell", "b1", "spectashell-keeper")
	if k.Path != want || k.System != runtime.GOOS+"-"+runtime.GOARCH || !k.Installed {
		t.Fatalf("Keeper = %+v", k)
	}
	if out, err := exec.Command(k.Path, "version").Output(); err != nil || strings.TrimSpace(string(out)) != "spectashell-keeper b1" {
		t.Fatalf("version: %q %v", out, err)
	}
	info, _ := os.Stat(k.Path)
	if info.Mode().Perm() != 0o700 {
		t.Fatalf("mode %o", info.Mode().Perm())
	}
	if _, err := os.Stat(filepath.Join(filepath.Dir(k.Path), ".complete")); err != nil {
		t.Fatal("not marked complete")
	}
	if runtime.GOOS == "darwin" {
		// The program's path is a link into the bundle, which arrives with its signature whole:
		// macOS knows the keeper by it (02-CONNECTIONS.md §1).
		if target, err := os.Readlink(k.Path); err != nil || target != "spectashell-keeper.app/Contents/MacOS/spectashell-keeper" {
			t.Fatalf("%s -> %q %v", k.Path, target, err)
		}
		app := filepath.Join(filepath.Dir(k.Path), "spectashell-keeper.app")
		if out, err := exec.Command("codesign", "--verify", "--strict", app).CombinedOutput(); err != nil {
			t.Fatalf("codesign --verify: %v\n%s", err, out)
		}
	}
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatalf("the old build is still there (%v)", err)
	}
	// The listing key's command finds the keeper through `current`, the build last put to use.
	if target, err := os.Readlink(filepath.Join(filepath.Dir(filepath.Dir(k.Path)), "current")); err != nil || target != "b1" {
		t.Fatalf("current -> %q %v", target, err)
	}
	// Installed: the next Ensure needs no binary.
	os.RemoveAll(dir)
	if k2, err := Ensure(c, dir, "b1"); err != nil || k2.Path != k.Path || k2.System != k.System || k2.Installed {
		t.Fatalf("second Ensure: %+v %v", k2, err)
	}
}

// A build whose program runs there — another device's attach or pages relay, its keepers being of
// an earlier build — keeps its folder when this device puts its own build there; a build nothing
// runs from goes. Until 2026-10-26 only keepers' builds stayed, and the Mac's connection lost its
// program to an iPad's install (2026-10-25).
func TestEnsureKeepsTheBuildsProgramsRunFrom(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	root := filepath.Join(s.Home, ".local", "share", "spectashell")
	running, idle := filepath.Join(root, "running-build"), filepath.Join(root, "idle-build")
	for _, d := range []string{running, idle} {
		if err := os.MkdirAll(d, 0o700); err != nil {
			t.Fatal(err)
		}
	}
	os.WriteFile(filepath.Join(idle, "spectashell-keeper"), []byte("idle"), 0o700)
	// A program running from the running build's folder: the keeper program's MCP server, which
	// runs while its input is open. (A copy of a system program would not run: macOS kills it.)
	program := filepath.Join(running, "spectashell-keeper")
	if out, err := exec.Command("go", "build", "-o", program, "github.com/kennss/spectashell-keeper/cmd/spectashell-keeper").CombinedOutput(); err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}
	cmd := exec.Command(program, "mcp")
	cmd.Env = append(os.Environ(), "HOME="+s.Home)
	input, err := cmd.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		input.Close()
		cmd.Wait()
	})

	if _, err := Ensure(connect(t, s), keepers(t, "b3"), "b3"); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(program); err != nil {
		t.Fatalf("the running build's program was removed: %v", err)
	}
	if _, err := os.Stat(idle); !os.IsNotExist(err) {
		t.Fatalf("the idle build is still there (%v)", err)
	}
}

func TestAHostWithoutGzipGetsTheKeeper(t *testing.T) {
	// A PATH with what the commands need, and no gzip.
	bin := t.TempDir()
	// A Mac is sent a tar, which unpacks it without gzip.
	for _, tool := range []string{"sh", "uname", "mkdir", "chmod", "mv", "cat", "touch", "rm", "ln", "tar"} {
		path, err := exec.LookPath(tool)
		if err != nil {
			t.Skip(tool, "not found")
		}
		os.Symlink(path, filepath.Join(bin, tool))
	}
	s := (&sshtest.Server{Password: "pw", Env: []string{"PATH=" + bin}}).Start(t)
	k, err := Ensure(connect(t, s), keepers(t, "b2"), "b2")
	if err != nil {
		t.Fatal(err)
	}
	if out, err := exec.Command(k.Path, "version").Output(); err != nil || strings.TrimSpace(string(out)) != "spectashell-keeper b2" {
		t.Fatalf("version: %q %v", out, err)
	}
}

func TestSystems(t *testing.T) {
	for in, want := range map[[2]string]string{{"Linux", "x86_64"}: "linux-amd64", {"Linux", "aarch64"}: "linux-arm64",
		{"Darwin", "arm64"}: "darwin-arm64", {"Darwin", "x86_64"}: "darwin-amd64"} {
		if got, err := systemOf(in[0], in[1]); err != nil || got != want {
			t.Errorf("%v: %q %v", in, got, err)
		}
	}
	// Named as the app's user knows it.
	if _, err := systemOf("FreeBSD", "amd64"); err == nil || !strings.Contains(err.Error(), "FreeBSD") ||
		!strings.HasPrefix(err.Error(), "SpectaShell has no keeper") {
		t.Fatalf("FreeBSD: %v", err)
	}
	if _, err := Ensure(nil, "", "bad build; rm -rf ~"); err == nil {
		t.Fatal("a build name with a command in it was taken")
	}
}

// A keeper whose SHA-256 on the host is not the app's binary's — damaged on its way — is removed
// before it is run, and its build is not marked complete.
func TestAKeeperThatArrivesDamagedIsNotKept(t *testing.T) {
	s := (&sshtest.Server{Password: "pw"}).Start(t)
	pkg, err := os.ReadFile(filepath.Join(keepers(t, "b3"), Package(keepertest.System)))
	if err != nil {
		t.Fatal(err)
	}
	wrong := strings.Repeat("0", 64)
	if isMac(keepertest.System) {
		err = placeBundle(connect(t, s), pkg, wrong, "b3", "spectashell-keeper b3")
	} else {
		err = place(connect(t, s), pkg, "gzip -dc", wrong, "b3", "spectashell-keeper b3")
	}
	if err == nil || !strings.Contains(err.Error(), damaged) {
		t.Fatalf("err = %v, want %q", err, damaged)
	}
	dir := filepath.Join(s.Home, ".local", "share", "spectashell", "b3")
	entries, _ := os.ReadDir(dir)
	if len(entries) != 0 {
		names := []string{}
		for _, e := range entries {
			names = append(names, e.Name())
		}
		t.Fatalf("left in %s: %v", dir, names)
	}
}
