// shell.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: where a Host's commands run (Docs/design/03-FILES.md §2.1): a host's exec channels over
// its SSH connection, or the Mac's own /bin/sh for the Mac's files. The iPad runs none (iOS starts
// no processes): a Host without a shell does that work in Go (nocommands.go).
//
// Notes:
// - A command is one line for a POSIX shell, as ssh sends it: the host's login shell reads it, the
//   Mac's /bin/sh here; every command the package writes means the same to both.
// - Stopping a command ends it now: the channel closed on a host, the process group killed here.

//go:build unix

package files

import (
	"errors"
	"io"

	"golang.org/x/crypto/ssh"
)

// errNoCommands is work asked of commands where none can run.
var errNoCommands = errors.New("no commands run here")

// shell starts commands where the files are.
type shell interface {
	// start runs command with stdin (nil: none) and its output; with pipeInput, stdin is instead a
	// pipe, returned to write to and close.
	start(command string, stdin io.Reader, stdout, stderr io.Writer, pipeInput bool) (running, io.WriteCloser, error)
}

// running is a command started.
type running interface {
	// wait waits for it to end: nil when it exited with 0.
	wait() error
	// stop ends it now.
	stop()
}

// sshShell runs commands on a host's exec channels.
type sshShell struct{ conn *ssh.Client }

func (s sshShell) start(command string, stdin io.Reader, stdout, stderr io.Writer, pipeInput bool) (running, io.WriteCloser, error) {
	session, err := s.conn.NewSession()
	if err != nil {
		return nil, nil, err
	}
	session.Stdout, session.Stderr = stdout, stderr
	var input io.WriteCloser
	if pipeInput {
		if input, err = session.StdinPipe(); err != nil {
			session.Close()
			return nil, nil, err
		}
	} else {
		session.Stdin = stdin
	}
	if err := session.Start(command); err != nil {
		session.Close()
		return nil, nil, err
	}
	return sshRunning{session}, input, nil
}

type sshRunning struct{ s *ssh.Session }

func (r sshRunning) wait() error {
	defer r.s.Close()
	return r.s.Wait()
}

func (r sshRunning) stop() { r.s.Close() }
