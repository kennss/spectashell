// shell.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-26
//
// Purpose: a plain SSH shell as a terminal's link (the engine's termhost.Link; Docs/DESIGN.md
// §5.2): a session channel with a pseudo-terminal of the pane's size, the terminal's variables
// offered as environment, then the shell. Nothing on the host keeps it: the link has no replay,
// and when the connection drops the terminal is lost, not ended.
//
// Notes:
// - The pseudo-terminal is xterm-256color, with ERASE as DEL and IUTF8 on, so Backspace and
//   UTF-8 line editing work on hosts whose defaults differ.
// - Offered environment (LANG, COLORTERM, TERM_PROGRAM, TERM_PROGRAM_VERSION) may be refused by a
//   host (sshd's AcceptEnv); a refusal is not an error.
// - Output arrives on the channel's data and, rarely with a pseudo-terminal, its extended data;
//   both go to the terminal, one at a time.
// - The program's end: exit-status (or exit-signal) ends the terminal; a connection that ends
//   without one loses it (termhost's OnLost), so the pane offers Reconnect.

package sshc

import (
	"errors"
	"io"
	"sync"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"

	"github.com/kennss/sdTerm/engine/keeper"
)

// Shell is a shell on a host, as a terminal's link.
type Shell struct {
	client  *Client
	release func()
	session *ssh.Session
	stdin   io.WriteCloser
	stdout  io.Reader
	stderr  io.Reader
	closed  sync.Once
}

// ShellOptions is how a shell is started.
type ShellOptions struct {
	Columns, Rows int
	// Environment offered to the host.
	Env map[string]string
	// Forward the agent (the route's hop asked for it).
	ForwardAgent bool
}

// OpenShell starts a shell on c. release is called when the shell is done with the connection
// (Pool.Get).
func OpenShell(c *Client, release func(), o ShellOptions) (*Shell, error) {
	session, err := c.NewSession()
	if err != nil {
		release()
		return nil, err
	}
	s := &Shell{client: c, release: release, session: session}
	fail := func(err error) (*Shell, error) {
		session.Close()
		release()
		return nil, err
	}
	if o.ForwardAgent {
		if err := c.forwardAgent(); err == nil {
			_ = agent.RequestAgentForwarding(session)
		}
	}
	for k, v := range o.Env {
		_ = session.Setenv(k, v)
	}
	cols, rows := max(o.Columns, 1), max(o.Rows, 1)
	modes := ssh.TerminalModes{ssh.ECHO: 1, ssh.VERASE: 127, ssh.IUTF8: 1,
		ssh.TTY_OP_ISPEED: 38400, ssh.TTY_OP_OSPEED: 38400}
	if err := session.RequestPty("xterm-256color", rows, cols, modes); err != nil {
		return fail(err)
	}
	if s.stdin, err = session.StdinPipe(); err != nil {
		return fail(err)
	}
	if s.stdout, err = session.StdoutPipe(); err != nil {
		return fail(err)
	}
	if s.stderr, err = session.StderrPipe(); err != nil {
		return fail(err)
	}
	if err := session.Shell(); err != nil {
		return fail(err)
	}
	return s, nil
}

// ReadEvents delivers the shell's output until it ends: its exit, or the connection's end
// (returned).
func (s *Shell) ReadEvents(ev keeper.Events) error {
	ev.ReplayEnd() // nothing kept: the shell is new
	var mu sync.Mutex
	var wg sync.WaitGroup
	pump := func(r io.Reader) {
		defer wg.Done()
		buf := make([]byte, 32*1024)
		for {
			n, err := r.Read(buf)
			if n > 0 {
				mu.Lock()
				ev.Output(buf[:n])
				mu.Unlock()
			}
			if err != nil {
				return
			}
		}
	}
	wg.Add(2)
	go pump(s.stdout)
	go pump(s.stderr)
	wg.Wait()
	err := s.session.Wait()
	var exit *ssh.ExitError
	var missing *ssh.ExitMissingError
	switch {
	case err == nil:
		ev.Exit(keeper.Exit{Code: 0})
		return io.EOF
	case errors.As(err, &exit):
		if exit.Signal() != "" {
			ev.Exit(keeper.Exit{Code: -1, Signal: "SIG" + exit.Signal()})
		} else {
			ev.Exit(keeper.Exit{Code: exit.ExitStatus()})
		}
		return io.EOF
	case errors.As(err, &missing):
		return errors.New("the connection ended")
	default:
		return err
	}
}

// Input writes to the shell's input.
func (s *Shell) Input(b []byte) error {
	_, err := s.stdin.Write(b)
	return err
}

// Resize tells the host the terminal's new size (window-change).
func (s *Shell) Resize(cols, rows int) error { return s.session.WindowChange(rows, cols) }

// SetMeta does nothing: no keeper holds the shell.
func (s *Shell) SetMeta(keeper.Meta) error { return nil }

// Hangup ends the shell: SIGHUP, as a terminal closing does, then the channel closes. No keeper
// holds it, so there is no one to tell who closed it.
func (s *Shell) Hangup(keeper.Who) {
	_ = s.session.Signal(ssh.SIGHUP)
	s.Close()
}

// Close ends the channel and lets go of the connection.
func (s *Shell) Close() {
	s.closed.Do(func() {
		s.session.Close()
		s.release()
	})
}
