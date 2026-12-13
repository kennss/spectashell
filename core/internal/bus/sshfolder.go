// sshfolder.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: the user's own SSH files and agent, read for the app's Keys and Known Hosts screens
// (design ROUND3.md §4): the public keys in ~/.ssh, the keys the agent holds, and the lines of
// ~/.ssh/known_hosts — each with its algorithm and OpenSSH fingerprint (ReadSSHFolder, SSHFolder).
//
// Notes:
//   - Read only: sdTerm never writes the user's files (02-CONNECTIONS.md §2); its own trusted keys
//     are its own known_hosts, listed by TrustedHostKeys.
//   - The folder is Start.ssh_dir; a device without one (the iPad, the iPhone) answers empty.
//   - The agent is SSH_AUTH_SOCK's, as a connection's is unless ~/.ssh/config names another for
//     its host (IdentityAgent); a per-host agent is not listed.
//   - What cannot be read (a file, the agent) is said in `error`, and the rest is still given.

//go:build unix

package bus

import (
	"bytes"
	"errors"
	"net"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshc"
)

func (c *Core) onReadSSHFolder(r *cpb.ReadSSHFolder) {
	answer := &cpb.SSHFolder{RequestId: r.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_SshFolder{SshFolder: answer}}) }()
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	dir := start.GetSshDir()
	if dir == "" {
		return
	}
	var problems []string
	home := filepath.Dir(dir)
	keys, err := publicKeyFiles(dir, home)
	if err != nil {
		problems = append(problems, err.Error())
	}
	answer.Keys = keys
	if socket := c.getenv("SSH_AUTH_SOCK"); socket != "" {
		held, err := agentKeys(socket)
		if err != nil {
			problems = append(problems, "the SSH agent: "+err.Error())
		}
		answer.AgentKeys = held
	}
	known, err := knownHostLines(filepath.Join(dir, "known_hosts"))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		problems = append(problems, err.Error())
	}
	answer.KnownHosts = known
	answer.Error = strings.Join(problems, "; ")
}

// publicKeyFiles reads every *.pub file in dir, by name.
func publicKeyFiles(dir, home string) ([]*cpb.LocalKey, error) {
	paths, err := filepath.Glob(filepath.Join(dir, "*.pub"))
	if err != nil {
		return nil, err
	}
	sort.Strings(paths)
	var out []*cpb.LocalKey
	var problems []string
	for _, path := range paths {
		data, err := os.ReadFile(path)
		if err != nil {
			problems = append(problems, err.Error())
			continue
		}
		key, comment, _, _, err := ssh.ParseAuthorizedKey(data)
		if err != nil {
			continue // not a key line (a certificate's companion, a stray file)
		}
		shown := path
		if rel, err := filepath.Rel(home, path); err == nil && !strings.HasPrefix(rel, "..") {
			shown = "~/" + rel
		}
		out = append(out, &cpb.LocalKey{Path: shown, Algorithm: key.Type(), Fingerprint: sshc.Fingerprint(key),
			Comment: comment})
	}
	if len(problems) > 0 {
		return out, errors.New(strings.Join(problems, "; "))
	}
	return out, nil
}

// agentKeys lists the keys the agent at socket holds.
func agentKeys(socket string) ([]*cpb.LocalKey, error) {
	conn, err := net.Dial("unix", socket)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	list, err := agent.NewClient(conn).List()
	if err != nil {
		return nil, err
	}
	out := make([]*cpb.LocalKey, 0, len(list))
	for _, k := range list {
		key, err := ssh.ParsePublicKey(k.Blob)
		if err != nil {
			continue
		}
		out = append(out, &cpb.LocalKey{Algorithm: key.Type(), Fingerprint: sshc.Fingerprint(key), Comment: k.Comment})
	}
	return out, nil
}

// knownHostLines reads the key lines of a known_hosts file, in order; comments, blank lines and
// lines no key is read from are left out, as ssh leaves them out.
func knownHostLines(path string) ([]*cpb.KnownHostEntry, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var out []*cpb.KnownHostEntry
	for _, line := range bytes.Split(data, []byte("\n")) {
		marker, hosts, key, _, _, err := ssh.ParseKnownHosts(line)
		if err != nil {
			continue
		}
		out = append(out, &cpb.KnownHostEntry{Hosts: strings.Join(hosts, ","), Algorithm: key.Type(),
			Fingerprint: sshc.Fingerprint(key), Marker: markerName(marker)})
	}
	return out, nil
}

func markerName(marker string) string {
	if marker == "" {
		return ""
	}
	return "@" + marker
}
