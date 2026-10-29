// crash_test.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-30
//
// Purpose: a crash in Go code is written down and read at the next start (Docs/design/01-DESIGN.md
// §4.4): a core started with a crash file, in a child process (this test binary re-run), dies of a
// deliberate panic, then of a nil dereference, on goroutines of their own; each time the file holds
// the runtime's report with the goroutine's stack, and the next core's Ready hands it over once.

//go:build unix

package bus

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// crashChild runs in the child: it starts a core with the crash file, then crashes as asked.
func crashChild(t *testing.T) {
	file, how := os.Getenv("SDTERM_CRASH_FILE"), os.Getenv("SDTERM_CRASH_HOW")
	if file == "" {
		return
	}
	a := newApp(t)
	a.start("", file)
	done := make(chan struct{})
	go func() {
		defer close(done)
		switch how {
		case "panic":
			deliberatePanic()
		case "nil":
			var p *struct{ n int }
			p.n++ // a nil dereference: SIGSEGV, which Go's handler turns into a panic
		}
	}()
	<-done
	time.Sleep(time.Second) // the crash ends the process before this
	os.Exit(0)
}

func deliberatePanic() { panic("deliberate crash for the test") }

func TestAGoCrashIsWrittenAndReadAtTheNextStart(t *testing.T) {
	if os.Getenv("SDTERM_CRASH_FILE") != "" {
		crashChild(t)
		return
	}
	for _, c := range []struct{ how, want, frame string }{
		{"panic", "panic: deliberate crash for the test", "deliberatePanic"},
		{"nil", "invalid memory address or nil pointer dereference", "crashChild"},
	} {
		t.Run(c.how, func(t *testing.T) {
			dir := t.TempDir()
			file := filepath.Join(dir, "crash.log")
			t.Setenv("SDTERM_TEST_KEEPERS", filepath.Join(dir, "k"))
			cmd := exec.Command(os.Args[0], "-test.run=^TestAGoCrashIsWrittenAndReadAtTheNextStart$")
			cmd.Env = append(os.Environ(), "SDTERM_CRASH_FILE="+file, "SDTERM_CRASH_HOW="+c.how)
			out, err := cmd.CombinedOutput()
			if err == nil {
				t.Fatalf("the child did not crash:\n%s", out)
			}
			report, err := os.ReadFile(file)
			if err != nil {
				t.Fatalf("no crash file: %v", err)
			}
			if !strings.Contains(string(report), c.want) || !strings.Contains(string(report), c.frame) {
				t.Fatalf("the crash file lacks %q or %q:\n%s", c.want, c.frame, report)
			}

			// The next start hands it over, once.
			a := newApp(t)
			ready := a.start("", file)
			if !strings.Contains(ready.GetPreviousCrash(), c.want) {
				t.Fatalf("Ready.previous_crash = %q", ready.GetPreviousCrash())
			}
			a.core.Stop()
			b := newApp(t)
			if again := b.start("", file); again.GetPreviousCrash() != "" {
				t.Fatalf("the crash was handed over twice")
			}
		})
	}
}
