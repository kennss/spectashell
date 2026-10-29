// trace.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: what a connection tells the user as it goes (Docs/design/02-CONNECTIONS.md §2): the
// stage it is in — reaching the host, checking its key, logging in — and a line for the
// connection's log, told to the Prompter when it is also a Tracer.
//
// Notes:
// - A line says what happened in the user's words and never holds a secret: a key is named by its
//   file or its fingerprint, a password or a code only as asked for, never as answered.
// - Tracing is optional: a Prompter that is not a Tracer (the listing's, a quiet check's) hears
//   nothing, and the connection goes on the same.

package sshc

import (
	"fmt"
	"os"
	"strings"
	"time"

	"golang.org/x/crypto/ssh"
)

// Stage is how far a connection has come.
type Stage int

const (
	// StageReaching is reaching the host: over TCP, a ProxyCommand, or the hop before it.
	StageReaching Stage = iota + 1
	// StageHostKey is checking the host's key, and asking about one never seen.
	StageHostKey
	// StageLogin is logging in.
	StageLogin
)

// Tracer is told how a connection goes, for the user to watch and to read afterwards.
type Tracer interface {
	Trace(stage Stage, line string)
}

// trace tells p, when it is a Tracer, a line of stage.
func trace(p Prompter, stage Stage, format string, args ...any) {
	if t, ok := p.(Tracer); ok {
		t.Trace(stage, fmt.Sprintf(format, args...))
	}
}

// millis says a duration in whole milliseconds ("12 ms").
func millis(d time.Duration) string {
	return fmt.Sprintf("%d ms", d.Milliseconds())
}

// keyName names a key for the log: its type and fingerprint ("ED25519 SHA256:aQUb…").
func keyName(key ssh.PublicKey) string {
	kind := strings.TrimPrefix(key.Type(), "ssh-")
	switch key.Type() {
	case ssh.KeyAlgoECDSA256:
		kind = "ECDSA P-256"
	case ssh.KeyAlgoED25519:
		kind = "ED25519"
	case ssh.KeyAlgoRSA:
		kind = "RSA"
	}
	return kind + " " + Fingerprint(key)
}

// tilde writes a path in the user's home from ~.
func tilde(path string) string {
	if home, err := os.UserHomeDir(); err == nil && home != "" && strings.HasPrefix(path, home+"/") {
		return "~" + strings.TrimPrefix(path, home)
	}
	return path
}
