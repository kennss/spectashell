// proxy_command.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-30
//
// Purpose: ProxyCommand (Docs/design/02-CONNECTIONS.md §2): a local program whose standard input
// and output are the connection to the host, run by the user's shell as ssh runs it. On the Mac
// only: iOS runs no programs.
//
// Notes:
// - The program's standard error is dropped; it ends when the connection is closed (its pipes
//   close and it is killed).

//go:build !ios

package sshc

import (
	"context"
	"io"
	"net"
	"os"
	"os/exec"
	"time"
)

// proxyCommand starts command and returns its standard streams as a connection.
func proxyCommand(ctx context.Context, command string) (net.Conn, error) {
	shell := os.Getenv("SHELL")
	if shell == "" {
		shell = "/bin/sh"
	}
	cmd := exec.Command(shell, "-c", "exec "+command)
	in, err := cmd.StdinPipe()
	if err != nil {
		return nil, err
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err := cmd.Start(); err != nil {
		return nil, err
	}
	go func() { _ = cmd.Wait() }()
	return &commandConn{Reader: out, in: in, cmd: cmd}, nil
}

// commandConn is a program's standard streams as a net.Conn.
type commandConn struct {
	io.Reader
	in  io.WriteCloser
	cmd *exec.Cmd
}

func (c *commandConn) Write(b []byte) (int, error) { return c.in.Write(b) }

func (c *commandConn) Close() error {
	c.in.Close()
	if c.cmd.Process != nil {
		_ = c.cmd.Process.Kill()
	}
	return nil
}

func (c *commandConn) LocalAddr() net.Addr              { return commandAddr{} }
func (c *commandConn) RemoteAddr() net.Addr             { return commandAddr{} }
func (c *commandConn) SetDeadline(time.Time) error      { return nil }
func (c *commandConn) SetReadDeadline(time.Time) error  { return nil }
func (c *commandConn) SetWriteDeadline(time.Time) error { return nil }

type commandAddr struct{}

func (commandAddr) Network() string { return "proxycommand" }
func (commandAddr) String() string  { return "proxycommand" }
