// keeperprogram_test.go
// Author: Kennt Kim
// Created: 2026-11-26 · Last updated: 2026-12-13
//
// Purpose: tests for the copies of the keeper program local shells run: a copy outlives the app
// it came from, is made once per build and still signed, and Clean removes only what nothing runs.
//
// Notes:
// - The program is the real keeper program, built by keepertest as the Mac app carries it (an app
//   bundle signed ad hoc beside a link to its executable; elsewhere a lone binary).
// - A process "running a build" is `spectashell-keeper keep` waiting on its configuration, which
//   the test never sends; it is killed at the test's end.

//go:build unix

package keeperprogram

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"github.com/kennss/spectashell/core/internal/keepertest"
)

func TestAKeeperProgramOutlivesTheAppItCameFrom(t *testing.T) {
	src := keepertest.Helpers(t, "1.0+1")
	p := Programs{Dir: filepath.Join(t.TempDir(), "keeper-programs"), Source: src, Build: "1.0+1"}
	var path string
	if err := p.Run(func(prog string) error { path = prog; return nil }); err != nil {
		t.Fatal(err)
	}
	if want := filepath.Join(p.Dir, "1.0+1", "spectashell-keeper"); path != want {
		t.Fatalf("the program is %s, want %s", path, want)
	}
	if runtime.GOOS == "darwin" {
		bundle := filepath.Join(p.Dir, "1.0+1", "spectashell-keeper.app")
		if out, err := exec.Command("codesign", "--verify", "--strict", bundle).CombinedOutput(); err != nil {
			t.Fatalf("the copy's signature: %v\n%s", err, out)
		}
	}
	// What an update does to the app: its bundle, Helpers and all, is deleted.
	if err := os.RemoveAll(filepath.Dir(src)); err != nil {
		t.Fatal(err)
	}
	out, err := exec.Command(path, "version").CombinedOutput()
	if err != nil {
		t.Fatalf("the copy no longer runs once the app is gone: %v\n%s", err, out)
	}
	if !strings.Contains(string(out), "1.0+1") {
		t.Fatalf("version said %q, want the build 1.0+1", out)
	}
}

func TestABuildIsCopiedOnce(t *testing.T) {
	p := Programs{Dir: t.TempDir(), Source: keepertest.Helpers(t, "1.0+1"), Build: "1.0+1"}
	var first, second string
	if err := p.Run(func(prog string) error { first = prog; return nil }); err != nil {
		t.Fatal(err)
	}
	before, err := os.Stat(first)
	if err != nil {
		t.Fatal(err)
	}
	if err := p.Run(func(prog string) error { second = prog; return nil }); err != nil {
		t.Fatal(err)
	}
	after, err := os.Stat(second)
	if err != nil {
		t.Fatal(err)
	}
	if first != second || !os.SameFile(before, after) {
		t.Fatalf("the second run copied again: %s, then %s", first, second)
	}
}

func TestCleanRemovesOnlyTheBuildsNothingRuns(t *testing.T) {
	src := keepertest.Helpers(t, "1.0+1")
	dir := t.TempDir()
	paths := map[string]string{}
	for _, b := range []string{"1.0+1", "1.0+2", "1.0+3"} {
		p := Programs{Dir: dir, Source: src, Build: b}
		if err := p.Run(func(prog string) error { paths[b] = prog; return nil }); err != nil {
			t.Fatal(err)
		}
	}
	// A copy half made by an app that ended while making it.
	if err := os.Mkdir(filepath.Join(dir, newPrefix+"123"), 0o700); err != nil {
		t.Fatal(err)
	}
	running := exec.Command(paths["1.0+2"], "keep")
	stdin, err := running.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := running.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { running.Process.Kill(); stdin.Close(); running.Wait() })

	if err := (Programs{Dir: dir, Source: src, Build: "1.0+3"}).Clean(); err != nil {
		t.Fatal(err)
	}
	var left []string
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, e := range entries {
		left = append(left, e.Name())
	}
	if got, want := strings.Join(left, " "), ".lock 1.0+2 1.0+3"; got != want {
		t.Fatalf("left %q, want %q: the build running and this one", got, want)
	}
}

func TestABuildThatIsNotPlainIsRefused(t *testing.T) {
	p := Programs{Dir: t.TempDir(), Source: keepertest.Helpers(t, "1.0+1"), Build: "../1"}
	if err := p.Run(func(string) error { return nil }); err == nil {
		t.Fatal("a build naming another folder was copied into")
	}
}
