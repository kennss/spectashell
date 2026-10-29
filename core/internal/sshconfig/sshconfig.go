// sshconfig.go
// Author: Kennt Kim
// Created: 2026-10-20 · Last updated: 2026-10-30
//
// Purpose: the user's ~/.ssh/config, the Mac's host book (Docs/design/02-CONNECTIONS.md §2): the
// places it names, each with the user, host name and port ssh would take for it, and everything ssh
// would take to connect to a name — its keys, jumps, agent — read by a small parser of our own
// (kevinburke/ssh_config fails a whole file on `Match user …`, limits Include to 5 levels and
// splits quoted paths).
//
// Notes:
// - Taken from SiliconDesk's host/internal/sshconfig/sshconfig.go on 2026-10-23, which lists the
//   book. Grown in sdTerm: Resolve, every option ssh would take to connect (Options), with the
//   options given more than once (IdentityFile) gathered in order; Load keeps the parsed file so a
//   name is resolved without reading it again; and ExpandTokens for the `%` tokens.
// - Listed: every name on a `Host` line with no `*` or `?` that does not start with `!`; a line with
//   several (`Host nas nas.local`) is one entry, the others its aliases.
// - Values are ssh's: every `Host` block whose patterns match the name, in file order (a `!`
//   pattern excluding), and options before the first block, the first value of each key winning —
//   except IdentityFile, CertificateFile and UserKnownHostsFile's files, each value of which adds to
//   the list. `Match` blocks are not evaluated — that runs `Match exec` commands and DNS lookups — and
//   a key one sets before the value is decided is marked as possibly different (MayDiffer).
// - `Include` is followed in place: globs in lexical order, relative paths from ~/.ssh, `~` allowed,
//   at most maxDepth deep (OpenSSH's limit); for a file picked away from ~/.ssh (ReadFile, the iPad's
//   Import), relative paths and `~` are from the file's own folder. A `Host` or `Match` line inside an included file does not
//   end the including file's block: after the include, its lines are its block's again.
// - Keywords are case-insensitive and take `=` or blanks; arguments may be double-quoted. HostName's
//   `%h` is the name. A missing file is an empty book, not an error.

package sshconfig

import (
	"bufio"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// maxDepth is how deep Include goes (OpenSSH's READCONF_MAX_DEPTH).
const maxDepth = 16

// Host is one place of the book.
type Host struct {
	// The name to give ssh (`ssh nas`), and the other names of its Host line.
	Alias   string
	Aliases []string
	// As ssh would take them; empty: ssh's own default (the local user, the alias, port 22).
	User, HostName, Port string
	// The hosts to go through (ProxyJump); empty: none.
	ProxyJump string
	// A Match block may change one of the values shown.
	MayDiffer bool
}

// block is a Host or Match line's scope: its patterns, or a Match.
type block struct {
	patterns []string // nil with match false: before any block (applies to every host)
	match    bool
}

// option is one keyword line, in the scope it was read in.
type option struct {
	scope      *block
	key, value string
}

type parser struct {
	home string
	// The folder relative Include paths start from: ~/.ssh, or a picked file's own (ReadFile).
	dotSSH  string
	options []option
	hosts   [][]string // the names of each listable Host line, in order
}

// Book is a parsed ~/.ssh/config.
type Book struct{ p *parser }

// Load reads the book from path (normally ~/.ssh/config); home is the user's home, for `~` and
// relative Include paths. A missing file is an empty book.
func Load(path, home string) (*Book, error) {
	return load(path, home, filepath.Join(home, ".ssh"))
}

func load(path, home, dotSSH string) (*Book, error) {
	p := &parser{home: home, dotSSH: dotSSH}
	if err := p.file(path, &block{}, 0); err != nil {
		if os.IsNotExist(err) {
			return &Book{p: &parser{home: home, dotSSH: dotSSH}}, nil
		}
		return nil, err
	}
	return &Book{p: p}, nil
}

// ReadFile lists the hosts of a config file away from any ~/.ssh — one picked on the iPad to
// import hosts from (Docs/design/06-SYNC.md §2): its own folder stands for ~/.ssh and for `~`.
func ReadFile(path string) ([]Host, error) {
	dir := filepath.Dir(path)
	b, err := load(path, dir, dir)
	if err != nil {
		return nil, err
	}
	return b.Hosts(), nil
}

// Read reads the book from path and lists its hosts (Load, Hosts).
func Read(path, home string) ([]Host, error) {
	b, err := Load(path, home)
	if err != nil {
		return nil, err
	}
	return b.Hosts(), nil
}

// Hosts lists the book's places, in file order.
func (b *Book) Hosts() []Host {
	var out []Host
	seen := map[string]bool{}
	for _, names := range b.p.hosts {
		alias := names[0]
		if seen[alias] {
			continue
		}
		seen[alias] = true
		o := b.Resolve(alias)
		out = append(out, Host{Alias: alias, Aliases: names[1:], User: o.User, HostName: o.HostName, Port: o.Port,
			ProxyJump: o.ProxyJump, MayDiffer: o.MayDiffer})
	}
	return out
}

// file reads one file in the scope of the line that included it.
func (p *parser) file(path string, scope *block, depth int) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		key, args := split(scanner.Text())
		if key == "" {
			continue
		}
		switch key {
		case "host":
			scope = &block{patterns: args}
			var names []string
			for _, a := range args {
				if !strings.ContainsAny(a, "*?") && !strings.HasPrefix(a, "!") {
					names = append(names, a)
				}
			}
			if len(names) > 0 {
				p.hosts = append(p.hosts, names)
			}
		case "match":
			scope = &block{match: true}
		case "include":
			if depth+1 >= maxDepth {
				continue
			}
			for _, pattern := range args {
				matches, _ := filepath.Glob(p.includePath(pattern))
				sort.Strings(matches)
				for _, m := range matches {
					_ = p.file(m, scope, depth+1)
				}
			}
		default:
			if len(args) > 0 {
				p.options = append(p.options, option{scope: scope, key: key, value: strings.Join(args, " ")})
			}
		}
	}
	return scanner.Err()
}

// includePath is an Include argument as a path: `~` the home, relative from ~/.ssh.
func (p *parser) includePath(s string) string {
	if s == "~" || strings.HasPrefix(s, "~/") {
		return filepath.Join(p.home, s[1:])
	}
	if !filepath.IsAbs(s) {
		return filepath.Join(p.dotSSH, s)
	}
	return s
}

// Options is what ssh would take to connect to a name; an empty value is ssh's default.
type Options struct {
	// HostName with `%h` replaced by the name; empty: the name itself.
	HostName, User, Port string
	// Every IdentityFile, in order, unexpanded (ExpandTokens, `~`).
	IdentityFiles  []string
	IdentitiesOnly bool
	// The agent's socket: a path, "SSH_AUTH_SOCK", "none" or a `$VARIABLE`; empty: SSH_AUTH_SOCK.
	IdentityAgent string
	// "[user@]host[:port],…" or "none"; ProxyCommand runs a program in place of the connection.
	ProxyJump, ProxyCommand string
	ForwardAgent            bool
	// UserKnownHostsFile's files, unexpanded.
	UserKnownHostsFiles []string
	// "yes", "no", "accept-new", "ask" or empty.
	StrictHostKeyChecking string
	// HostKeyAlias names the host's key in known_hosts in place of the host.
	HostKeyAlias string
	// Seconds, as written; empty: ssh's default.
	ConnectTimeout, ServerAliveInterval string
	// A Match block may change one of these (it is not evaluated).
	MayDiffer bool
}

// single are the keys whose first value wins, and where each goes.
func (o *Options) single() map[string]*string {
	return map[string]*string{"hostname": &o.HostName, "user": &o.User, "port": &o.Port,
		"identityagent": &o.IdentityAgent, "proxyjump": &o.ProxyJump, "proxycommand": &o.ProxyCommand,
		"stricthostkeychecking": &o.StrictHostKeyChecking, "hostkeyalias": &o.HostKeyAlias,
		"connecttimeout": &o.ConnectTimeout, "serveraliveinterval": &o.ServerAliveInterval}
}

// Resolve is what ssh would take to connect to name: an alias of the book, or any host name.
func (b *Book) Resolve(name string) Options {
	var o Options
	values := o.single()
	var identitiesOnly, forwardAgent, knownHosts string
	flags := map[string]*string{"identitiesonly": &identitiesOnly, "forwardagent": &forwardAgent,
		"userknownhostsfile": &knownHosts}
	decided := map[string]bool{}
	for _, opt := range b.p.options {
		target, ok := values[opt.key]
		if !ok {
			target, ok = flags[opt.key]
		}
		gathered := opt.key == "identityfile"
		if !ok && !gathered || decided[opt.key] {
			continue
		}
		switch {
		case opt.scope.match:
			o.MayDiffer = true
		case opt.scope.patterns == nil || matches(name, opt.scope.patterns):
			if gathered {
				o.IdentityFiles = append(o.IdentityFiles, opt.value)
				continue
			}
			*target = opt.value
			decided[opt.key] = true
		}
	}
	o.HostName = strings.ReplaceAll(o.HostName, "%h", name)
	o.IdentitiesOnly = strings.EqualFold(identitiesOnly, "yes")
	o.ForwardAgent = strings.EqualFold(forwardAgent, "yes")
	if knownHosts != "" {
		o.UserKnownHostsFiles = strings.Fields(knownHosts)
	}
	return o
}

// Tokens are what `%` stands for in IdentityFile, ProxyCommand and the like (ssh_config(5)).
type Tokens struct {
	// %h the host name, %n the name as given, %p the port, %r the remote user, %u the local user,
	// %d the local home.
	Host, Name, Port, RemoteUser, LocalUser, Home string
}

// ExpandTokens replaces the `%` tokens of s, and a leading `~` with the home; `%%` is `%`, and an
// unknown token is left as it is.
func ExpandTokens(s string, t Tokens) string {
	if s == "~" || strings.HasPrefix(s, "~/") {
		s = t.Home + s[1:]
	}
	var out strings.Builder
	for i := 0; i < len(s); i++ {
		if s[i] != '%' || i+1 == len(s) {
			out.WriteByte(s[i])
			continue
		}
		i++
		switch s[i] {
		case '%':
			out.WriteByte('%')
		case 'h':
			out.WriteString(t.Host)
		case 'n':
			out.WriteString(t.Name)
		case 'p':
			out.WriteString(t.Port)
		case 'r':
			out.WriteString(t.RemoteUser)
		case 'u':
			out.WriteString(t.LocalUser)
		case 'd':
			out.WriteString(t.Home)
		default:
			out.WriteByte('%')
			out.WriteByte(s[i])
		}
	}
	return out.String()
}

// matches says whether name matches a Host line's patterns: one positive pattern matches and no
// negated one does.
func matches(name string, patterns []string) bool {
	hit := false
	for _, pat := range patterns {
		if neg, ok := strings.CutPrefix(pat, "!"); ok {
			if glob(neg, name) {
				return false
			}
			continue
		}
		hit = hit || glob(pat, name)
	}
	return hit
}

// glob is ssh's pattern: `*` any run, `?` one character, case-insensitive.
func glob(pattern, name string) bool {
	pattern, name = strings.ToLower(pattern), strings.ToLower(name)
	if pattern == "" {
		return name == ""
	}
	switch pattern[0] {
	case '*':
		for i := 0; i <= len(name); i++ {
			if glob(pattern[1:], name[i:]) {
				return true
			}
		}
		return false
	case '?':
		return name != "" && glob(pattern[1:], name[1:])
	default:
		return name != "" && name[0] == pattern[0] && glob(pattern[1:], name[1:])
	}
}

// split reads a line into its keyword (lower case) and arguments; a comment or blank line is "".
func split(line string) (string, []string) {
	line = strings.TrimSpace(line)
	if line == "" || strings.HasPrefix(line, "#") {
		return "", nil
	}
	var words []string
	var cur strings.Builder
	quoted, inWord := false, false
	for i := 0; i < len(line); i++ {
		c := line[i]
		switch {
		case c == '"':
			quoted = !quoted
			inWord = true
		// `=` separates the keyword from its value (`User=root`, `User = root`), and only that.
		case !quoted && (c == ' ' || c == '\t' || (c == '=' && (len(words) == 0 || len(words) == 1 && !inWord))):
			if inWord {
				words = append(words, cur.String())
				cur.Reset()
				inWord = false
			}
		case !quoted && c == '#' && !inWord:
			i = len(line) // a comment after the arguments
		default:
			cur.WriteByte(c)
			inWord = true
		}
	}
	if inWord {
		words = append(words, cur.String())
	}
	if len(words) == 0 {
		return "", nil
	}
	return strings.ToLower(words[0]), words[1:]
}
