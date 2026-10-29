// forward.go
// Author: Kennt Kim
// Created: 2026-10-29 · Last updated: 2026-10-30
//
// Purpose: the agent a connection forwards to its host when the user turned Agent Forwarding on
// (Docs/design/02-CONNECTIONS.md §2): the keys of the Mac's SSH agent, as OpenSSH forwards them,
// and this device's key, which signs for the host only once the device's owner says so, each time.
//
// Notes:
// - A forwarded agent lets whoever has root on the host use it while the connection lasts: to log in
//   elsewhere as the user, or to sign a commit. OpenSSH forwards the agent itself, and its keys sign
//   whatever the host asks unless the user added them with `ssh-add -c`. This device's key is
//   offered too, and each signature it is asked for becomes a question to the app (SignForwarded),
//   which asks Face ID, Touch ID or the device's password, saying which host asks and what for
//   (signPurpose): a host cannot use it behind the user's back (a review of 2026-10-29). An iPad or
//   iPhone, which has no SSH agent, forwards this device's key alone.
// - Once the owner turns one of the host's requests down, the device key is no longer offered on
//   that connection and every later request for it is refused without asking: a host that asks
//   again and again cannot fill the screen with checks. Connecting again offers it again.
// - The host may not change the agent: adding, removing and locking keys are refused, though
//   OpenSSH's forwarded agent allows them. The host has no business with the user's agent beyond
//   signing.
// - What a signature is for is read from the data: an SSH login's request (RFC 4252 §7) names the
//   user it logs in as, never the host, which is the other end's to know; an SSHSIG blob (ssh-keygen
//   -Y sign, git's SSH signing) names its namespace. Anything else is "sign data".

package sshc

import (
	"bytes"
	"context"
	"errors"
	"sync"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"
)

// errNotHere is what the forwarded agent answers a host that tries to change it.
var errNotHere = errors.New("a forwarded agent's keys are not changed from the host")

// errDeclined is a request for the device key after the owner turned one down on the connection.
var errDeclined = errors.New("the device's owner turned this host's requests down")

// DeviceKeyComment is the device key's comment in the forwarded agent's list (`ssh-add -l` there).
const DeviceKeyComment = "SpectaShell device key (asks on the device)"

// forwardedAgent is what a connection forwards: the Mac's agent's keys, then this device's key.
type forwardedAgent struct {
	// The Mac's agent; nil: none (an iPad, or no SSH_AUTH_SOCK).
	inner agent.ExtendedAgent
	// The device key's public half; nil: none.
	device ssh.PublicKey
	// The host it is forwarded to, as Hop.Label names it, for the question.
	host string
	p    Prompter
	// The connection's: a question still open when it ends is withdrawn.
	ctx context.Context

	mu       sync.Mutex
	declined bool
}

// newForwardedAgent is the agent forwarded to host; nil when there is nothing to forward.
func newForwardedAgent(ctx context.Context, inner agent.ExtendedAgent, device ssh.PublicKey, host string,
	p Prompter) *forwardedAgent {
	if inner == nil && device == nil {
		return nil
	}
	return &forwardedAgent{inner: inner, device: device, host: host, p: p, ctx: ctx}
}

// offersDevice says whether the device key is offered: there is one, and no request was turned down.
func (a *forwardedAgent) offersDevice() bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.device != nil && !a.declined
}

func (a *forwardedAgent) isDevice(key ssh.PublicKey) bool {
	return a.device != nil && bytes.Equal(key.Marshal(), a.device.Marshal())
}

func (a *forwardedAgent) List() ([]*agent.Key, error) {
	var out []*agent.Key
	if a.inner != nil {
		keys, err := a.inner.List()
		if err != nil {
			return nil, err
		}
		for _, k := range keys {
			if !a.isDevice(k) {
				out = append(out, k)
			}
		}
	}
	if a.offersDevice() {
		out = append(out, &agent.Key{Format: a.device.Type(), Blob: a.device.Marshal(), Comment: DeviceKeyComment})
	}
	return out, nil
}

func (a *forwardedAgent) Sign(key ssh.PublicKey, data []byte) (*ssh.Signature, error) {
	return a.SignWithFlags(key, data, 0)
}

func (a *forwardedAgent) SignWithFlags(key ssh.PublicKey, data []byte, flags agent.SignatureFlags) (*ssh.Signature, error) {
	if !a.isDevice(key) {
		if a.inner == nil {
			return nil, errors.New("no such key")
		}
		return a.inner.SignWithFlags(key, data, flags)
	}
	if !a.offersDevice() {
		return nil, errDeclined
	}
	raw, err := a.p.SignForwarded(a.ctx, a.host, data, signPurpose(data))
	if err != nil {
		if errors.Is(err, ErrCancelled) {
			a.mu.Lock()
			a.declined = true
			a.mu.Unlock()
		}
		return nil, err
	}
	// A P-256 key signs with SHA-256 whatever the flags say; they choose RSA's hash only.
	return deviceSignature(a.device, raw)
}

func (a *forwardedAgent) Signers() ([]ssh.Signer, error) { return nil, errNotHere }
func (a *forwardedAgent) Add(agent.AddedKey) error       { return errNotHere }
func (a *forwardedAgent) Remove(ssh.PublicKey) error     { return errNotHere }
func (a *forwardedAgent) RemoveAll() error               { return errNotHere }
func (a *forwardedAgent) Lock([]byte) error              { return errNotHere }
func (a *forwardedAgent) Unlock([]byte) error            { return errNotHere }
func (a *forwardedAgent) Extension(string, []byte) ([]byte, error) {
	return nil, agent.ErrExtensionUnsupported
}

// signPurpose is what a signature over data is for, as the owner is told: "log in as kennt on
// another host", "sign a git commit or tag", "sign a file", or "sign data".
func signPurpose(data []byte) string {
	if namespace, ok := sshsigNamespace(data); ok {
		switch namespace {
		case "git":
			return "sign a git commit or tag"
		case "file":
			return "sign a file"
		default:
			return "sign data for " + namespace
		}
	}
	if user := loginUser(data); user != "" {
		return "log in as " + user + " on another host"
	}
	return "sign data"
}

// loginUser is the user an SSH login's signed request (RFC 4252 §7) logs in as: its session id,
// SSH_MSG_USERAUTH_REQUEST (50), the user, the service, "publickey", TRUE, the algorithm and the key
// — and, in OpenSSH's host-bound form (publickey-hostbound-v00@openssh.com, OpenSSH 8.9 on), the
// host's key after them. "" when data is none of these.
func loginUser(data []byte) string {
	var plain struct {
		Session []byte
		Kind    byte
		User    string
		Service string
		Method  string
		Signed  bool
		Algo    string
		Key     []byte
	}
	if err := ssh.Unmarshal(data, &plain); err == nil && plain.Kind == 50 && plain.Method == "publickey" {
		return plain.User
	}
	var bound struct {
		Session []byte
		Kind    byte
		User    string
		Service string
		Method  string
		Signed  bool
		Algo    string
		Key     []byte
		HostKey []byte
	}
	if err := ssh.Unmarshal(data, &bound); err == nil && bound.Kind == 50 &&
		bound.Method == "publickey-hostbound-v00@openssh.com" {
		return bound.User
	}
	return ""
}

// sshsigNamespace is the namespace of an SSHSIG blob to sign (OpenSSH's PROTOCOL.sshsig): the magic
// "SSHSIG", then the namespace, the reserved field, the hash's name and the message's hash.
func sshsigNamespace(data []byte) (string, bool) {
	const magic = "SSHSIG"
	if !bytes.HasPrefix(data, []byte(magic)) {
		return "", false
	}
	var blob struct {
		Namespace string
		Reserved  string
		Hash      string
		Digest    string
	}
	if err := ssh.Unmarshal(data[len(magic):], &blob); err != nil || blob.Namespace == "" {
		return "", false
	}
	return blob.Namespace, true
}
