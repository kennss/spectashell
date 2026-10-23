// hostkeys.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: the host keys this device trusts (Docs/DESIGN.md §5.2), as OpenSSH trusts them: a key
// never seen is shown to the user (its fingerprint) and saved once trusted; a key other than the
// one trusted for the host is refused, until the user forgets the old one.
//
// Notes:
// - Two kinds of file, both OpenSSH's known_hosts format (hashed names and markers included, read
//   by x/crypto's knownhosts): sdTerm's own, read and written, and the user's (~/.ssh/known_hosts,
//   or UserKnownHostsFile), read only, so a host the user already trusts is not asked about again.
// - The rules are SiliconDesk's KnownHosts.swift's, moved to the core; its file format kept, with
//   "[host]:port" for a port other than 22 (knownhosts.Normalize).
// - Algorithms: a host offers several keys, and x/crypto checks whichever the handshake picks. A
//   host whose Ed25519 key is trusted and which picks its ECDSA key would look changed, so the
//   handshake asks for the algorithms of the keys already trusted (algorithms), as OpenSSH does.
// - Writes take mu, so two connections trusting keys at once both land.

package sshc

import (
	"bufio"
	"context"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/knownhosts"
)

// KnownHosts is sdTerm's known_hosts file and the user's.
type KnownHosts struct {
	// Own is sdTerm's file; empty: keys are trusted for this connection only.
	Own string

	mu sync.Mutex
}

// HostKeyChangedError is a host that presented a key other than the one trusted for it.
type HostKeyChangedError struct {
	// As known_hosts names it.
	Host string
	Key  ssh.PublicKey
	// The key trusted, and the file it is in.
	Trusted     ssh.PublicKey
	TrustedFile string
}

func (e *HostKeyChangedError) Error() string {
	return fmt.Sprintf("%s presented a different %s key (%s) from the one trusted in %s (%s): it may be "+
		"someone in between, or the host was reinstalled. Not connected.", e.Host, e.Key.Type(),
		Fingerprint(e.Key), e.TrustedFile, Fingerprint(e.Trusted))
}

// Fingerprint is OpenSSH's: "SHA256:" and the unpadded base64 of the key's SHA-256.
func Fingerprint(key ssh.PublicKey) string {
	sum := sha256.Sum256(key.Marshal())
	return "SHA256:" + base64.RawStdEncoding.EncodeToString(sum[:])
}

// files are the hop's known_hosts files that exist, sdTerm's first.
func (k *KnownHosts) files(hop Hop) []string {
	var out []string
	for _, f := range append([]string{k.Own}, hop.KnownHostsFiles...) {
		if f != "" && exists(f) {
			out = append(out, f)
		}
	}
	return out
}

// callback checks the hop's host key, asking p about one never seen.
func (k *KnownHosts) callback(ctx context.Context, hop Hop, p Prompter) ssh.HostKeyCallback {
	return func(_ string, remote net.Addr, key ssh.PublicKey) error {
		k.mu.Lock()
		files := k.files(hop)
		k.mu.Unlock()
		var keyErr *knownhosts.KeyError
		if len(files) > 0 {
			check, err := knownhosts.New(files...)
			if err != nil {
				return fmt.Errorf("reading known hosts: %w", err)
			}
			// x/crypto's check takes host:port, and finds "host" lines for port 22 itself.
			err = check(hop.KnownHostsAddress, remote, key)
			if err == nil {
				return nil
			}
			if !errors.As(err, &keyErr) {
				return err // revoked, or unreadable
			}
			if len(keyErr.Want) > 0 {
				return &HostKeyChangedError{Host: hop.KnownHostsName, Key: key, Trusted: keyErr.Want[0].Key,
					TrustedFile: keyErr.Want[0].Filename}
			}
		}
		ok, err := p.TrustHostKey(ctx, hop.Label(), key)
		if err != nil {
			return err
		}
		if !ok {
			return ErrCancelled
		}
		return k.add(hop.KnownHostsName, key)
	}
}

// algorithms are the host key algorithms of the keys trusted for the hop, for the handshake to ask
// for; nil when none is, so the host may pick.
func (k *KnownHosts) algorithms(hop Hop) []string {
	k.mu.Lock()
	files := k.files(hop)
	k.mu.Unlock()
	if len(files) == 0 {
		return nil
	}
	check, err := knownhosts.New(files...)
	if err != nil {
		return nil
	}
	// A key that is never trusted lists, in its error, the keys that are.
	probe := ssh.PublicKey(probeKey)
	var keyErr *knownhosts.KeyError
	if err := check(hop.KnownHostsAddress, &net.TCPAddr{}, probe); !errors.As(err, &keyErr) {
		return nil
	}
	var out []string
	seen := map[string]bool{}
	for _, w := range keyErr.Want {
		for _, a := range algorithmsFor(w.Key) {
			if !seen[a] {
				seen[a] = true
				out = append(out, a)
			}
		}
	}
	return out
}

// probeKey is a key no host has: an Ed25519 key of zeros.
var probeKey = func() ssh.PublicKey {
	k, err := ssh.NewPublicKey(ed25519.PublicKey(make([]byte, ed25519.PublicKeySize)))
	if err != nil {
		panic(err)
	}
	return k
}()

// add appends a trusted key to sdTerm's file.
func (k *KnownHosts) add(host string, key ssh.PublicKey) error {
	if k.Own == "" {
		return nil
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	if err := os.MkdirAll(filepath.Dir(k.Own), 0o700); err != nil {
		return err
	}
	f, err := os.OpenFile(k.Own, os.O_WRONLY|os.O_CREATE|os.O_APPEND, 0o600)
	if err != nil {
		return err
	}
	_, err = fmt.Fprintln(f, knownhosts.Line([]string{host}, key))
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	return err
}

// Forget removes the keys trusted for host (as known_hosts names it) from sdTerm's file. The
// user's own files are not touched: a key trusted there is forgotten with `ssh-keygen -R`.
func (k *KnownHosts) Forget(host string) error {
	if k.Own == "" {
		return nil
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	f, err := os.Open(k.Own)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	var kept []string
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		line := scanner.Text()
		if !names(line, host) {
			kept = append(kept, line)
		}
	}
	f.Close()
	if err := scanner.Err(); err != nil {
		return err
	}
	text := strings.Join(kept, "\n")
	if text != "" {
		text += "\n"
	}
	tmp := k.Own + ".new"
	if err := os.WriteFile(tmp, []byte(text), 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, k.Own)
}

// names says whether a known_hosts line is for host: its first field (after a marker) lists it.
func names(line, host string) bool {
	fields := strings.Fields(line)
	if len(fields) > 0 && strings.HasPrefix(fields[0], "@") {
		fields = fields[1:]
	}
	if len(fields) == 0 || strings.HasPrefix(fields[0], "#") {
		return false
	}
	for _, n := range strings.Split(fields[0], ",") {
		if n == host {
			return true
		}
	}
	return false
}
