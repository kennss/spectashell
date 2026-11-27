// auth.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-11-27
//
// Purpose: logging in to a host (Docs/design/02-CONNECTIONS.md §2), in OpenSSH's order: what the
// host allows with "none" (Tailscale SSH), the agent's keys, the key files, this device's key, then
// keyboard-interactive (a one-time code) and password — asked of the user each time, never stored.
//
// Notes:
// - x/crypto asks the host whether it takes a key before signing with it, so a key file's
//   passphrase is asked, and the device key's owner asked (Face ID, in the app), only for a key the
//   host takes (lazySigner, deviceSigner): a key file is read for its public key alone — the .pub beside it, else
//   the public half an OpenSSH key keeps unencrypted — and decrypted when it must sign.
// - A key the host takes that cannot sign — its passphrase turned down (Cancel), the device key's
//   owner check turned down or failed — stops the login (Login.stop): x/crypto (v0.58) counts a
//   signer's error as that method failing and goes on to keyboard-interactive and password, so
//   the user was asked a password for a host that holds the key, and then offered to put the
//   device key there (the M5 iPad, 2026-10-24). The password and keyboard-interactive methods
//   answer with the stop, asking nothing, and Dial returns it. A wrong passphrase is asked again,
//   up to three times.
// - The device key's owner who could not be asked, the app not being in front (iOS shows Face ID
//   only over an app in front), is ErrNotInFront: it stops the login as a check turned down does,
//   and a terminal connecting again by itself waits for the app to come to the front (bus,
//   02-CONNECTIONS.md §4).
// - RSA keys sign with rsa-sha2-512 or -256 when the host lists them (server-sig-algs), else
//   ssh-rsa: the signers say which they can (ssh.MultiAlgorithmSigner).
// - The device key's signature comes from the app as P-256's raw r and s (CryptoKit's
//   rawRepresentation), or Ed25519's 64 bytes on a device without a Secure Enclave.
// - The login is recorded (Login): whether a key signed and whether a password or prompt was
//   typed, so the caller can offer to put the device key on a host that took a password.
// - The login is traced (trace.go): the keys offered, the one the host took, what it asked —
//   never what was answered.

package sshc

import (
	"context"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"os"
	"strings"
	"sync"

	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"
)

// ErrCancelled is a question the user turned down: the connection stops.
var ErrCancelled = errors.New("cancelled")

// ErrNotInFront is the device key's owner not asked: the app was not in front, where a device asks
// (Face ID, its password). The connection stops; the user was asked nothing.
var ErrNotInFront = errors.New("the app was not in front to ask for this device's key")

// SecretKind is what a secret question asks for.
type SecretKind int

const (
	SecretPassword SecretKind = iota + 1
	SecretPassphrase
	SecretPrompt
)

// Secret is something to type, asked of the user.
type Secret struct {
	Kind SecretKind
	// The host's words for a prompt; the key file for a passphrase.
	Prompt string
	Echo   bool
	// A keyboard-interactive login's name and instruction.
	Name, Instruction string
}

// Prompter asks the user, or the app, what a connection needs. host is the hop asking, as
// Hop.Label shows it. Each returns ErrCancelled when the user turned the question down, the signers
// ErrNotInFront when the device key's owner could not be asked, or the context's error when the
// connection stopped meanwhile.
type Prompter interface {
	// TrustHostKey asks whether to trust a key never seen for the host q names.
	TrustHostKey(ctx context.Context, q KeyQuestion) (bool, error)
	Secret(ctx context.Context, host string, q Secret) (string, error)
	// SignWithDeviceKey signs data with the device key (01-DESIGN.md §4.3).
	SignWithDeviceKey(ctx context.Context, host string, data []byte) ([]byte, error)
	// SignForwarded signs data with the device key for host, to which the agent is forwarded
	// (forward.go): the host asks, for purpose ("log in as kennt on another host"). The owner is
	// asked each time, and turning it down is ErrCancelled.
	SignForwarded(ctx context.Context, host string, data []byte, purpose string) ([]byte, error)
}

// Login is what happened while logging in to a hop.
type Login struct {
	mu sync.Mutex
	// A key signed: the host took a key.
	keySigned bool
	// The device key signed: the host holds it.
	deviceSigned bool
	// A password or a keyboard-interactive answer was typed.
	typed bool
	// Why a key the host took could not sign: the login stops with it.
	stopped error
}

// stop ends the login with err: the methods after the key's answer with it, asking nothing.
func (l *Login) stop(err error) {
	l.mu.Lock()
	if l.stopped == nil {
		l.stopped = err
	}
	l.mu.Unlock()
}

// stoppedBy is why the login stopped; nil while it goes on.
func (l *Login) stoppedBy() error {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.stopped
}

// TypedOnly says the host was logged in to with something typed and no key.
func (l *Login) TypedOnly() bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.typed && !l.keySigned
}

// SignedWithKey says the host took a key — the agent's, a key file's or this device's — so the user
// holds it there, and logs in without typing anything.
func (l *Login) SignedWithKey() bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.keySigned
}

// UsedDeviceKey says the host took this device's key: it holds it in its authorized_keys.
func (l *Login) UsedDeviceKey() bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.deviceSigned
}

// how says how the host was logged in to, for the log ("with this device's key").
func (l *Login) how() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	switch {
	case l.deviceSigned:
		return "with this device's key"
	case l.keySigned:
		return "with a key"
	case l.typed:
		return "with what was typed"
	}
	return "without a key or a password"
}

func (l *Login) mark(signed, typed bool) {
	l.mu.Lock()
	l.keySigned = l.keySigned || signed
	l.typed = l.typed || typed
	l.mu.Unlock()
}

// Keys is what a login may sign with besides the hop's files and agent.
type Keys struct {
	// The device key's public half; nil: none.
	Device ssh.PublicKey
}

// authMethods are the ways to log in to hop, in order. The agent connection, when one was made, is
// returned for agent forwarding and closed by the caller.
func authMethods(ctx context.Context, hop Hop, keys Keys, p Prompter, login *Login) ([]ssh.AuthMethod, agent.ExtendedAgent, io.Closer) {
	label := hop.Label()
	var ag agent.ExtendedAgent
	var agentConn io.Closer
	if hop.Agent != "" {
		if c, err := net.Dial("unix", hop.Agent); err == nil {
			ag, agentConn = agent.NewClient(c), c
		}
	}
	signers := func() ([]ssh.Signer, error) {
		files := fileSigners(ctx, hop, p, login)
		var out []ssh.Signer
		var offers []string
		if ag != nil {
			if list, err := ag.Signers(); err == nil {
				n := 0
				for _, s := range list {
					if !hop.IdentitiesOnly || offered(files, s.PublicKey()) {
						out = append(out, &markingSigner{Signer: s, login: login, took: func() {
							trace(p, StageLogin, "%s took the agent's key %s", label, keyName(s.PublicKey()))
						}})
						n++
					}
				}
				if n > 0 {
					offers = append(offers, fmt.Sprintf("%d of the agent's keys", n))
				}
			}
		}
		for _, f := range files {
			if ag == nil || !agentHolds(ag, f.PublicKey()) {
				out = append(out, f)
				offers = append(offers, tilde(f.path))
			}
		}
		if keys.Device != nil {
			out = append(out, &deviceSigner{public: keys.Device, login: login, sign: func(data []byte) ([]byte, error) {
				return p.SignWithDeviceKey(ctx, label, data)
			}, took: func() { trace(p, StageLogin, "%s took this device's key", label) }})
			offers = append(offers, "this device's key")
		}
		if len(offers) == 0 {
			trace(p, StageLogin, "Logging in to %s as %s, with no key to offer", label, hop.User)
		} else {
			trace(p, StageLogin, "Logging in to %s as %s, offering %s", label, hop.User, strings.Join(offers, ", "))
		}
		return out, nil
	}
	challenge := func(name, instruction string, questions []string, echos []bool) ([]string, error) {
		if err := login.stoppedBy(); err != nil {
			return nil, err
		}
		answers := make([]string, len(questions))
		for i, q := range questions {
			trace(p, StageLogin, "%s asks: %s", label, strings.TrimSpace(q))
			a, err := p.Secret(ctx, label, Secret{Kind: SecretPrompt, Prompt: q, Echo: echos[i], Name: name,
				Instruction: instruction})
			if err != nil {
				return nil, err
			}
			answers[i] = a
		}
		if len(questions) > 0 {
			login.mark(false, true)
		}
		return answers, nil
	}
	password := func() (string, error) {
		if err := login.stoppedBy(); err != nil {
			return "", err
		}
		trace(p, StageLogin, "Asking for %s's password", label)
		s, err := p.Secret(ctx, label, Secret{Kind: SecretPassword, Prompt: label + "'s password"})
		if err == nil {
			login.mark(false, true)
		}
		return s, err
	}
	return []ssh.AuthMethod{
		ssh.PublicKeysCallback(signers),
		ssh.RetryableAuthMethod(ssh.KeyboardInteractive(challenge), 3),
		ssh.RetryableAuthMethod(ssh.PasswordCallback(password), 3),
	}, ag, agentConn
}

// fileSigners reads the hop's key files for their public keys; a file that cannot be read is
// skipped, as ssh skips it.
func fileSigners(ctx context.Context, hop Hop, p Prompter, login *Login) []*lazySigner {
	var out []*lazySigner
	seen := map[string]bool{}
	for _, path := range hop.IdentityFiles {
		pem, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		public, signer := publicKeyOf(path, pem)
		if public == nil || seen[string(public.Marshal())] {
			continue
		}
		seen[string(public.Marshal())] = true
		path := path
		out = append(out, &lazySigner{public: public, login: login, path: path, unlock: func() (ssh.Signer, error) {
			return unlock(ctx, hop.Label(), path, pem, signer, p)
		}, took: func() { trace(p, StageLogin, "%s took %s", hop.Label(), tilde(path)) }})
	}
	return out
}

// publicKeyOf is a key file's public key, and its signer when it needs no passphrase.
func publicKeyOf(path string, pem []byte) (ssh.PublicKey, ssh.Signer) {
	signer, err := ssh.ParsePrivateKey(pem)
	if err == nil {
		return signer.PublicKey(), signer
	}
	if line, err := os.ReadFile(path + ".pub"); err == nil {
		if public, _, _, _, err := ssh.ParseAuthorizedKey(line); err == nil {
			return public, nil
		}
	}
	var missing *ssh.PassphraseMissingError
	if errors.As(err, &missing) && missing.PublicKey != nil {
		return missing.PublicKey, nil
	}
	return nil, nil
}

// unlock is the key file's signer, asking for its passphrase when it has one.
func unlock(ctx context.Context, host, path string, pem []byte, signer ssh.Signer, p Prompter) (ssh.Signer, error) {
	if signer != nil {
		return signer, nil
	}
	for try := 0; try < 3; try++ {
		phrase, err := p.Secret(ctx, host, Secret{Kind: SecretPassphrase, Prompt: path})
		if err != nil {
			return nil, err
		}
		s, err := ssh.ParsePrivateKeyWithPassphrase(pem, []byte(phrase))
		if err == nil {
			return s, nil
		}
		if !errors.Is(err, x509.IncorrectPasswordError) {
			return nil, fmt.Errorf("%s: %w", path, err)
		}
	}
	return nil, fmt.Errorf("%s: the passphrase was wrong three times", path)
}

// lazySigner is a key file's key: it offers the public key, and reads the private key — asking for
// its passphrase — only when the host took the key and it must sign.
type lazySigner struct {
	public ssh.PublicKey
	login  *Login
	// The key's file, and what is told when the host took it.
	path   string
	took   func()
	unlock func() (ssh.Signer, error)

	mu     sync.Mutex
	signer ssh.Signer
}

func (s *lazySigner) PublicKey() ssh.PublicKey { return s.public }

func (s *lazySigner) Sign(rand io.Reader, data []byte) (*ssh.Signature, error) {
	return s.SignWithAlgorithm(rand, data, "")
}

func (s *lazySigner) SignWithAlgorithm(rand io.Reader, data []byte, algorithm string) (*ssh.Signature, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.signer == nil {
		s.took()
		signer, err := s.unlock()
		if err != nil {
			s.login.stop(err)
			return nil, err
		}
		s.signer = signer
	}
	sig, err := signWith(s.signer, rand, data, algorithm)
	if err == nil {
		s.login.mark(true, false)
	}
	return sig, err
}

// Algorithms are the signature algorithms the key can make: all three for RSA, else its type.
func (s *lazySigner) Algorithms() []string { return algorithmsFor(s.public) }

// deviceSigner is this device's key, which the app signs with (01-DESIGN.md §4.3).
type deviceSigner struct {
	public ssh.PublicKey
	login  *Login
	// Told when the host took the key, before the owner is asked.
	took func()
	// sign returns the raw signature: P-256's r and s, or Ed25519's.
	sign func(data []byte) ([]byte, error)
}

func (s *deviceSigner) PublicKey() ssh.PublicKey { return s.public }

func (s *deviceSigner) Sign(rand io.Reader, data []byte) (*ssh.Signature, error) {
	return s.SignWithAlgorithm(rand, data, "")
}

func (s *deviceSigner) SignWithAlgorithm(_ io.Reader, data []byte, _ string) (*ssh.Signature, error) {
	s.took()
	raw, err := s.sign(data)
	if err != nil {
		s.login.stop(err)
		return nil, err
	}
	sig, err := deviceSignature(s.public, raw)
	if err == nil {
		s.login.mark(true, false)
		s.login.mu.Lock()
		s.login.deviceSigned = true
		s.login.mu.Unlock()
	}
	return sig, err
}

func (s *deviceSigner) Algorithms() []string { return algorithmsFor(s.public) }

// markingSigner is an agent's key, which records the login when it signs.
type markingSigner struct {
	ssh.Signer
	login *Login
	// Told when the host took the key.
	took func()
}

func (s *markingSigner) SignWithAlgorithm(rand io.Reader, data []byte, algorithm string) (*ssh.Signature, error) {
	s.took()
	sig, err := signWith(s.Signer, rand, data, algorithm)
	if err == nil {
		s.login.mark(true, false)
	}
	return sig, err
}

func (s *markingSigner) Algorithms() []string { return algorithmsFor(s.PublicKey()) }

func signWith(signer ssh.Signer, rand io.Reader, data []byte, algorithm string) (*ssh.Signature, error) {
	if as, ok := signer.(ssh.AlgorithmSigner); ok && algorithm != "" {
		return as.SignWithAlgorithm(rand, data, algorithm)
	}
	return signer.Sign(rand, data)
}

func algorithmsFor(key ssh.PublicKey) []string {
	if key.Type() == ssh.KeyAlgoRSA {
		return []string{ssh.KeyAlgoRSASHA512, ssh.KeyAlgoRSASHA256, ssh.KeyAlgoRSA}
	}
	return []string{key.Type()}
}

// deviceSignature is the SSH signature of the device key's raw signature.
func deviceSignature(key ssh.PublicKey, raw []byte) (*ssh.Signature, error) {
	switch key.Type() {
	case ssh.KeyAlgoECDSA256:
		if len(raw) != 64 {
			return nil, fmt.Errorf("a P-256 signature of %d bytes, want 64", len(raw))
		}
		r, s := new(big.Int).SetBytes(raw[:32]), new(big.Int).SetBytes(raw[32:])
		return &ssh.Signature{Format: ssh.KeyAlgoECDSA256, Blob: ssh.Marshal(struct{ R, S *big.Int }{r, s})}, nil
	case ssh.KeyAlgoED25519:
		if len(raw) != 64 {
			return nil, fmt.Errorf("an Ed25519 signature of %d bytes, want 64", len(raw))
		}
		return &ssh.Signature{Format: ssh.KeyAlgoED25519, Blob: raw}, nil
	}
	return nil, fmt.Errorf("a device key of type %s", key.Type())
}

// offered says whether key is one of the files' keys.
func offered(files []*lazySigner, key ssh.PublicKey) bool {
	for _, f := range files {
		if string(f.public.Marshal()) == string(key.Marshal()) {
			return true
		}
	}
	return false
}

// agentHolds says whether the agent has key, so the file's copy need not be offered again.
func agentHolds(ag agent.ExtendedAgent, key ssh.PublicKey) bool {
	list, err := ag.List()
	if err != nil {
		return false
	}
	for _, k := range list {
		if string(k.Marshal()) == string(key.Marshal()) {
			return true
		}
	}
	return false
}
