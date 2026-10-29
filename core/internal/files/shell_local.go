// shell_local.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: the Mac's own /bin/sh for the Mac's files (shell.go; Docs/design/03-FILES.md §2.1): the
// Mac app is not sandboxed, so its file manager runs on the Mac what it runs on a Mac host — cp -a,
// the Finder's ~/.Trash, zip and tar, sips — and the code is the same. Linux has it too, for the
// core's tests there.
//
// Notes:
// - Each command is a process group of its own, so stopping it kills what it started as well (a
//   cp under the untilClosed script, a tar under sh -c), not only the shell.

//go:build unix && !ios

package files

import (
	"io"
	"os/exec"
	"syscall"
)

// localShell is this device's shell.
func localShell() shell { return deviceShell{} }

type deviceShell struct{}

func (deviceShell) start(command string, stdin io.Reader, stdout, stderr io.Writer, pipeInput bool) (running, io.WriteCloser, error) {
	cmd := exec.Command("/bin/sh", "-c", command)
	cmd.Stdout, cmd.Stderr = stdout, stderr
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	var input io.WriteCloser
	var err error
	if pipeInput {
		if input, err = cmd.StdinPipe(); err != nil {
			return nil, nil, err
		}
	} else {
		cmd.Stdin = stdin
	}
	if err := cmd.Start(); err != nil {
		return nil, nil, err
	}
	return deviceRunning{cmd}, input, nil
}

type deviceRunning struct{ cmd *exec.Cmd }

func (r deviceRunning) wait() error { return r.cmd.Wait() }

// stop kills the command's process group.
func (r deviceRunning) stop() { _ = syscall.Kill(-r.cmd.Process.Pid, syscall.SIGKILL) }
