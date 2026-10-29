// hostkeys.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-30
//
// Purpose: the host keys this device trusts (Docs/design/02-CONNECTIONS.md §2), as OpenSSH trusts
// them: a key never seen is shown to the user (its fingerprint) and saved once trusted; a key other
// than the one trusted for the host is refused, until the user forgets the old one.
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
// - sdTerm's file syncs between the user's devices (Docs/design/06-SYNC.md §1): Trusted lists it,
//   Trust adds what another device trusted, Forget takes one key or all of a host's, and OnChange
//   says when the user trusted a key on a connection — the one change the caller did not ask for.
//   The user's own files never sync.
// - A key never seen for the host is asked about with the names it is trusted for already, in
//   sdTerm's file and the user's (KeyQuestion.KnownAs): the machine by another address, which the
//   question then says, so the first connection's warning is kept for keys no one has seen
//   (2026-10-27).

package sshc

import (
	"bufio"
	"bytes"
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
	// OnChange, if set, is called after a connection added a key the user trusted to Own (never
	// under mu); Trust and Forget, which a caller asks for, do not call it.
	OnChange func()

	mu sync.Mutex
}

// TrustedKey is one line of sdTerm's file: a host, as known_hosts names it, and its key.
type TrustedKey struct {
	Host string
	Key  ssh.PublicKey
}

// changed tells OnChange.
func (k *KnownHosts) changed() {
	if k.OnChange != nil {
		k.OnChange()
	}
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

// KeyQuestion is a host key never seen for the host it is asked about.
type KeyQuestion struct {
	// Host is the hop, as its label names it ("kennt@nas").
	Host string
	Key  ssh.PublicKey
	// KnownAs are the names the same key is trusted for already in the files checked — sdTerm's
	// own, then the user's — most likely the machine by another address ("203.0.113.10" asked
	// as "100.64.0.10"); empty: none. A hashed name cannot be told and is left out. A key not
	// known says nothing of the machine: one machine shows each address the type of key trusted
	// for it, and holds several.
	KnownAs []string
}

// knownAs are the names key is trusted for in files, each once, in the files' order (KeyQuestion).
func knownAs(files []string, key ssh.PublicKey) []string {
	want := key.Marshal()
	var names []string
	seen := map[string]bool{}
	for _, f := range files {
		rest, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		for len(rest) > 0 {
			marker, hosts, known, _, next, err := ssh.ParseKnownHosts(rest)
			if err != nil {
				break
			}
			rest = next
			if marker != "" || !bytes.Equal(known.Marshal(), want) {
				continue
			}
			for _, h := range hosts {
				if !strings.HasPrefix(h, "|") && !seen[h] {
					seen[h] = true
					names = append(names, h)
				}
			}
		}
	}
	return names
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
		trace(p, StageHostKey, "%s presented its key %s", hop.Label(), keyName(key))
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
				trace(p, StageHostKey, "It is the key trusted for %s", hop.KnownHostsName)
				return nil
			}
			if !errors.As(err, &keyErr) {
				return err // revoked, or unreadable
			}
			if len(keyErr.Want) > 0 {
				trace(p, StageHostKey, "It is not the key trusted for %s, %s: refused", hop.KnownHostsName,
					keyName(keyErr.Want[0].Key))
				return &HostKeyChangedError{Host: hop.KnownHostsName, Key: key, Trusted: keyErr.Want[0].Key,
					TrustedFile: keyErr.Want[0].Filename}
			}
		}
		q := KeyQuestion{Host: hop.Label(), Key: key, KnownAs: knownAs(files, key)}
		if len(q.KnownAs) > 0 {
			trace(p, StageHostKey, "No key is trusted for %s yet; this one is for %s: asking whether to trust it here too",
				hop.KnownHostsName, strings.Join(q.KnownAs, ", "))
		} else {
			trace(p, StageHostKey, "No key is trusted for %s yet: asking whether to trust this one", hop.KnownHostsName)
		}
		ok, err := p.TrustHostKey(ctx, q)
		if err != nil {
			return err
		}
		if !ok {
			trace(p, StageHostKey, "The key was not trusted")
			return ErrCancelled
		}
		trace(p, StageHostKey, "Trusted it for %s", hop.KnownHostsName)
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

// add appends a key the user trusted to sdTerm's file, and tells OnChange.
func (k *KnownHosts) add(host string, key ssh.PublicKey) error {
	added, err := k.trust([]TrustedKey{{Host: host, Key: key}})
	if added {
		k.changed()
	}
	return err
}

// Trusted lists sdTerm's file, in its order. Lines it cannot read as a plain host and key (a
// comment, a marker, a hashed name — sdTerm writes none) are left out.
func (k *KnownHosts) Trusted() ([]TrustedKey, error) {
	if k.Own == "" {
		return nil, nil
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	lines, err := k.lines()
	if err != nil {
		return nil, err
	}
	var out []TrustedKey
	for _, line := range lines {
		if t, ok := parseLine(line); ok {
			out = append(out, t)
		}
	}
	return out, nil
}

// Trust appends to sdTerm's file each key it does not hold yet for its host.
func (k *KnownHosts) Trust(keys []TrustedKey) error {
	_, err := k.trust(keys)
	return err
}

// trust is Trust, saying whether a key was added.
func (k *KnownHosts) trust(keys []TrustedKey) (bool, error) {
	if k.Own == "" || len(keys) == 0 {
		return false, nil
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	lines, err := k.lines()
	if err != nil {
		return false, err
	}
	have := map[string]bool{}
	for _, line := range lines {
		if t, ok := parseLine(line); ok {
			have[t.id()] = true
		}
	}
	var text strings.Builder
	for _, t := range keys {
		if t.Host == "" || t.Key == nil || have[t.id()] {
			continue
		}
		have[t.id()] = true
		text.WriteString(knownhosts.Line([]string{t.Host}, t.Key) + "\n")
	}
	if text.Len() == 0 {
		return false, nil
	}
	if err := os.MkdirAll(filepath.Dir(k.Own), 0o700); err != nil {
		return false, err
	}
	f, err := os.OpenFile(k.Own, os.O_WRONLY|os.O_CREATE|os.O_APPEND, 0o600)
	if err != nil {
		return false, err
	}
	_, err = f.WriteString(text.String())
	if cerr := f.Close(); err == nil {
		err = cerr
	}
	return err == nil, err
}

// Forget removes from sdTerm's file the key trusted for host (as known_hosts names it), or, with
// key nil, every key trusted for it. The user's own files are not touched: a key trusted there is
// forgotten with `ssh-keygen -R`.
func (k *KnownHosts) Forget(host string, key ssh.PublicKey) error {
	if k.Own == "" {
		return nil
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	lines, err := k.lines()
	if err != nil || lines == nil {
		return err
	}
	var kept []string
	for _, line := range lines {
		if names(line, host) && (key == nil || lineKeyIs(line, key)) {
			continue
		}
		kept = append(kept, line)
	}
	if len(kept) == len(lines) {
		return nil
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

// lines reads sdTerm's file, under mu; nil when there is none.
func (k *KnownHosts) lines() ([]string, error) {
	f, err := os.Open(k.Own)
	if os.IsNotExist(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var lines []string
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		lines = append(lines, scanner.Text())
	}
	return lines, scanner.Err()
}

// id names a trusted key by its host and key, to tell two lines apart.
func (t TrustedKey) id() string {
	return t.Host + " " + string(t.Key.Marshal())
}

// parseLine reads a line of one plain host and its key.
func parseLine(line string) (TrustedKey, bool) {
	marker, hosts, key, _, _, err := ssh.ParseKnownHosts([]byte(line))
	if err != nil || marker != "" || len(hosts) != 1 || strings.HasPrefix(hosts[0], "|") {
		return TrustedKey{}, false
	}
	return TrustedKey{Host: hosts[0], Key: key}, true
}

// lineKeyIs says whether a known_hosts line holds key.
func lineKeyIs(line string, key ssh.PublicKey) bool {
	_, _, k, _, _, err := ssh.ParseKnownHosts([]byte(line))
	return err == nil && bytes.Equal(k.Marshal(), key.Marshal())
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
