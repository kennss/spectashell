// route.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: where a connection goes, hop by hop (Docs/design/02-CONNECTIONS.md §2): a destination as
// ssh takes it — an alias of ~/.ssh/config or [user@]host, and what overrides the file — turned
// into the hosts to connect through, each with its user, port, keys, agent and known_hosts name, as
// OpenSSH would take them.
//
// Notes:
// - Each jump (ProxyJump) is resolved through the book as ssh resolves it, its own ProxyJump
//   included, at most maxJumps hops in all; "none" goes directly. ProxyCommand applies to the first
//   hop only, and only when there is no ProxyJump (OpenSSH takes whichever it reads first; the
//   book keeps both, so ProxyJump wins here, which is the same for every file that sets one).
// - Keys: every IdentityFile, with `%` tokens and `~` expanded; with none, ssh's defaults that
//   exist (id_rsa, id_ecdsa, id_ed25519). IdentitiesOnly limits the agent's keys to those.
// - The agent: IdentityAgent, else SSH_AUTH_SOCK; "none" is no agent.
// - A host's name in known_hosts is HostKeyAlias, else the host, as "[host]:port" when the port is
//   not 22 (knownhosts.Normalize).

package sshc

import (
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"golang.org/x/crypto/ssh/knownhosts"

	"github.com/kennss/spectashell/core/internal/sshconfig"
)

// maxJumps is how many hosts a route may have, jumps included.
const maxJumps = 8

// Destination is where to connect, as ssh takes it.
type Destination struct {
	// An alias of the book, or a host; "user@" in front gives the user.
	Host string
	// Overrides of the book; empty and 0: the book's.
	User string
	Port int
	// "[user@]host[:port],…" or "none"; empty: the book's.
	Jump string
	// Forward the agent, whatever the book says; the book's ForwardAgent applies otherwise.
	ForwardAgent bool
}

// Env is what a route is resolved with.
type Env struct {
	// The book (~/.ssh/config); nil on a device without one.
	Book *sshconfig.Book
	// The user's home and SSH folder; SSHDir empty: no keys or known_hosts of the user's.
	Home, SSHDir string
	// The local user's name, the default remote user.
	LocalUser string
	// The environment, for SSH_AUTH_SOCK and IdentityAgent's `$VARIABLE`.
	Getenv func(string) string
}

// Hop is one host of a route.
type Hop struct {
	// The name as given (an alias), and the host and port connected to.
	Name, Host string
	Port       int
	User       string
	// Key files to offer, in order, and whether the agent offers only their keys.
	IdentityFiles  []string
	IdentitiesOnly bool
	// The agent's socket; empty: none.
	Agent        string
	ForwardAgent bool
	// A program whose standard input and output are the connection (first hop only).
	ProxyCommand string
	// The host's name in known_hosts ("host", "[host]:port"), the host and port it is checked as
	// (HostKeyAlias or the host, with the port), and the user's own known_hosts files (read, never written).
	KnownHostsName, KnownHostsAddress string
	KnownHostsFiles                   []string
	// 0: the defaults (dial.go).
	ConnectTimeout, AliveInterval time.Duration
}

// Address is the hop's host:port.
func (h Hop) Address() string { return net.JoinHostPort(h.Host, strconv.Itoa(h.Port)) }

// Label is how the hop is shown: user@name, with the port when it is not 22.
func (h Hop) Label() string {
	s := h.User + "@" + h.Name
	if h.Port != 22 {
		s += ":" + strconv.Itoa(h.Port)
	}
	return s
}

// Route resolves d into its hops, the jumps first and d's host last.
func Route(d Destination, env Env) ([]Hop, error) {
	return route(d, env, 0)
}

// route resolves d with depth hosts already before it.
func route(d Destination, env Env, depth int) ([]Hop, error) {
	user, name := splitUser(d.Host)
	if depth >= maxJumps {
		return nil, fmt.Errorf("%s: more than %d hosts on the way (a ProxyJump that loops?)", name, maxJumps)
	}
	if name == "" {
		return nil, errors.New("no host to connect to")
	}
	var o sshconfig.Options
	if env.Book != nil {
		o = env.Book.Resolve(name)
	}
	hop := Hop{Name: name, Host: name, Port: 22, User: env.LocalUser}
	if o.HostName != "" {
		hop.Host = o.HostName
	}
	switch {
	case d.User != "":
		hop.User = d.User
	case user != "":
		hop.User = user
	case o.User != "":
		hop.User = o.User
	}
	switch {
	case d.Port != 0:
		hop.Port = d.Port
	case o.Port != "":
		p, err := strconv.Atoi(o.Port)
		if err != nil || p < 1 || p > 65535 {
			return nil, fmt.Errorf("%s: port %q in ~/.ssh/config", name, o.Port)
		}
		hop.Port = p
	}
	tokens := sshconfig.Tokens{Host: hop.Host, Name: name, Port: strconv.Itoa(hop.Port), RemoteUser: hop.User,
		LocalUser: env.LocalUser, Home: env.Home}
	if env.SSHDir != "" {
		for _, f := range o.IdentityFiles {
			hop.IdentityFiles = append(hop.IdentityFiles, sshconfig.ExpandTokens(f, tokens))
		}
		if len(hop.IdentityFiles) == 0 {
			for _, f := range []string{"id_rsa", "id_ecdsa", "id_ed25519"} {
				if path := filepath.Join(env.SSHDir, f); exists(path) {
					hop.IdentityFiles = append(hop.IdentityFiles, path)
				}
			}
		}
		hop.IdentitiesOnly = o.IdentitiesOnly
		hop.Agent = agentSocket(o.IdentityAgent, tokens, env)
		for _, f := range o.UserKnownHostsFiles {
			hop.KnownHostsFiles = append(hop.KnownHostsFiles, sshconfig.ExpandTokens(f, tokens))
		}
		if len(hop.KnownHostsFiles) == 0 {
			hop.KnownHostsFiles = []string{filepath.Join(env.SSHDir, "known_hosts")}
		}
	}
	hop.ForwardAgent = d.ForwardAgent || o.ForwardAgent
	alias := hop.Host
	if o.HostKeyAlias != "" {
		alias = o.HostKeyAlias
	}
	hop.KnownHostsAddress = net.JoinHostPort(alias, strconv.Itoa(hop.Port))
	hop.KnownHostsName = knownhosts.Normalize(hop.KnownHostsAddress)
	hop.ConnectTimeout = seconds(o.ConnectTimeout)
	hop.AliveInterval = seconds(o.ServerAliveInterval)

	jump := d.Jump
	if jump == "" {
		jump = o.ProxyJump
	}
	if jump == "" || jump == "none" {
		if o.ProxyCommand != "" && o.ProxyCommand != "none" {
			hop.ProxyCommand = sshconfig.ExpandTokens(o.ProxyCommand, tokens)
		}
		return []Hop{hop}, nil
	}
	var hops []Hop
	for _, j := range strings.Split(jump, ",") {
		jd, err := parseJump(strings.TrimSpace(j))
		if err != nil {
			return nil, fmt.Errorf("%s: ProxyJump %q: %w", name, jump, err)
		}
		// A jump's own route continues from the hops before it: its jumps come first.
		via, err := route(jd, env, depth+len(hops)+1)
		if err != nil {
			return nil, err
		}
		if len(hops) > 0 {
			via = via[len(via)-1:] // an inner hop's own ProxyJump applies only when it is the first
		}
		hops = append(hops, via...)
	}
	hops = append(hops, hop)
	if depth+len(hops) > maxJumps {
		return nil, fmt.Errorf("%s: more than %d hosts on the way (a ProxyJump that loops?)", name, maxJumps)
	}
	return hops, nil
}

// parseJump reads one ProxyJump entry, "[user@]host[:port]" (an IPv6 host in brackets).
func parseJump(s string) (Destination, error) {
	if s == "" {
		return Destination{}, errors.New("an empty host")
	}
	if strings.Contains(s, "://") {
		s = strings.TrimPrefix(s, "ssh://")
	}
	user, hostport := splitUser(s)
	host, port := hostport, 0
	if h, p, err := net.SplitHostPort(hostport); err == nil {
		n, err := strconv.Atoi(p)
		if err != nil || n < 1 || n > 65535 {
			return Destination{}, fmt.Errorf("port %q", p)
		}
		host, port = h, n
	}
	if user != "" {
		host = user + "@" + host
	}
	return Destination{Host: host, Port: port}, nil
}

// splitUser splits "user@host" (the last @, as ssh does).
func splitUser(s string) (user, host string) {
	if i := strings.LastIndex(s, "@"); i >= 0 {
		return s[:i], s[i+1:]
	}
	return "", s
}

// agentSocket is IdentityAgent's socket: SSH_AUTH_SOCK by default, none for "none".
func agentSocket(v string, t sshconfig.Tokens, env Env) string {
	getenv := env.Getenv
	if getenv == nil {
		getenv = os.Getenv
	}
	switch {
	case v == "" || v == "SSH_AUTH_SOCK":
		return getenv("SSH_AUTH_SOCK")
	case v == "none":
		return ""
	case strings.HasPrefix(v, "$"):
		return getenv(v[1:])
	default:
		return sshconfig.ExpandTokens(v, t)
	}
}

func seconds(s string) time.Duration {
	n, err := strconv.Atoi(s)
	if err != nil || n <= 0 {
		return 0
	}
	return time.Duration(n) * time.Second
}

func exists(path string) bool {
	_, err := os.Stat(path)
	return err == nil
}
