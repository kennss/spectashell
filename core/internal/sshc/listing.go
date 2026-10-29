// listing.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: this device's listing key (Docs/design/02-CONNECTIONS.md §3): a second key of the
// device's, which signs without asking its owner, put on a host beside the device key but
// restricted there to one command — the keeper program listing its keepers — so the Running section
// lists every kept host on every device with no Face ID, while opening a shell still asks for it.
//
// Notes:
// - The restriction is the host's, not the app's: `restrict` turns off a terminal, every
//   forwarding and the agent, and `command="…"` runs ListingCommand whatever the client asks
//   (OpenSSH's forced command). Someone holding the device unlocked could use the key only to
//   read the names of the shells kept there and their last lines, which the app shows them anyway.
// - ListingCommand names the keeper program by the `current` link the installer keeps to the build
//   last installed there (install.Ensure), since the line outlives any one build. It runs in the
//   login's shell (sh -c, bash, zsh, fish and csh all read $HOME the same).
// - Decided with Kennt on 2026-10-25 after looking at how other clients do it: Termius, Prompt and
//   the rest ask Face ID at every login with a Secure Enclave key and show only the sessions of
//   the device in hand.

package sshc

import (
	"context"
	"io"

	"golang.org/x/crypto/ssh"
)

// ListingCommand is what a host runs for the listing key, whatever is asked.
const ListingCommand = `$HOME/.local/share/spectashell/current/spectashell-keeper list`

// ListingLine is the authorized_keys line for key (an authorized_keys line itself, "ecdsa-sha2-…
// AAAA… comment") restricted to ListingCommand.
func ListingLine(key string) string {
	return `restrict,command="` + ListingCommand + `" ` + key
}

// DialListing connects along hops, the last logging in with only the listing key: public, its
// public half, and sign, which returns its raw signature (P-256's r and s, or Ed25519's) without
// asking anyone. Hops before it log in as Dial's do, asking p.
func (d *Dialer) DialListing(ctx context.Context, hops []Hop, p Prompter, public ssh.PublicKey,
	sign func([]byte) ([]byte, error)) (*Client, error) {
	return d.dial(ctx, hops, p, &listingSigner{public: public, sign: sign})
}

// RunListing runs the listing key's command on c — the host runs its own, whatever is sent — and
// returns what it printed.
func RunListing(c *Client) ([]byte, error) {
	s, err := c.NewSession()
	if err != nil {
		return nil, err
	}
	defer s.Close()
	return s.Output("list")
}

// listingSigner is the listing key, which the app signs with without asking.
type listingSigner struct {
	public ssh.PublicKey
	sign   func(data []byte) ([]byte, error)
}

func (s *listingSigner) PublicKey() ssh.PublicKey { return s.public }

func (s *listingSigner) Sign(rand io.Reader, data []byte) (*ssh.Signature, error) {
	return s.SignWithAlgorithm(rand, data, "")
}

func (s *listingSigner) SignWithAlgorithm(_ io.Reader, data []byte, _ string) (*ssh.Signature, error) {
	raw, err := s.sign(data)
	if err != nil {
		return nil, err
	}
	return deviceSignature(s.public, raw)
}

func (s *listingSigner) Algorithms() []string { return algorithmsFor(s.public) }
