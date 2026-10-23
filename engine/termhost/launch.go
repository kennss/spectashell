// launch.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: what a terminal's program is, before a keeper starts it: the user's login shell or a
// command, its folder, and its environment with the terminal's variables and, for a login shell,
// shell integration (Docs/DESIGN.md §5.1; SiliconDesk's PROTOCOL.md §7.1, §7.7).
//
// Notes:
// - Taken from SiliconDesk's host/internal/termhost/termhost.go (LoginShell, TerminalEnv and their
//   helpers) and host/internal/session/terminal.go (lookPath, and how a login shell gets shell
//   integration) on 2026-10-23. Changed: TERM_PROGRAM is the engine user's, not built in; the
//   login shell is read from the user database before $SHELL, since a Mac app's $SHELL is the one
//   launchd gave at login and a `chsh` since is not in it (usershell_*.go). Fixed: a locale that
//   is not UTF-8 is replaced, not followed, by LANG=C.UTF-8 (SiliconDesk's TerminalEnv left the
//   old LANG first, which getenv returns); and a variable the engine's user gives (Extra) replaces
//   the terminal's own instead of following it — a LANG or TERM given there came after
//   LANG=C.UTF-8 or TERM=xterm-256color and was never read (found by SiliconDesk on 2026-10-23).
// - A login shell runs as "-<name>" (argv[0] with a dash), as login(1) starts it.

//go:build unix

package termhost

import (
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"sort"
	"strings"

	"github.com/kennss/sdTerm/engine/shellinteg"
)

// Program is what a keeper runs: Path is executed with Argv (Argv[0] may differ, "-zsh"), in
// Dir, with exactly Env.
type Program struct {
	Path string
	Argv []string
	Dir  string
	Env  []string
}

// Launch describes the program a terminal should run.
type Launch struct {
	// Argv is the command and its arguments; empty runs the user's login shell as a login shell.
	Argv []string
	// Dir is its folder; empty is the user's home.
	Dir string
	// Env is the environment it starts from (the engine's user removes what must not leak, such
	// as an app's own variables).
	Env []string
	// TermProgram is TERM_PROGRAM's value: the application's name ("sdTerm").
	TermProgram string
	// Extra is added after the terminal's variables, so these win.
	Extra map[string]string
	// IntegrationDir, when not empty and Argv is, is where the shell integration scripts are
	// written; the login shell then loads them (shellinteg.Inject). Empty: no integration.
	IntegrationDir string
}

// Prepare turns a Launch into the Program to start.
func Prepare(l Launch) (Program, error) {
	home, _ := os.UserHomeDir()
	dir := l.Dir
	if dir == "" {
		dir = home
	}
	env := TerminalEnv(l.Env, l.TermProgram, l.Extra)
	if len(l.Argv) == 0 {
		path := LoginShell(env)
		argv := []string{"-" + filepath.Base(path)}
		if l.IntegrationDir != "" {
			// Scripts that cannot be written leave the shell as it would start without them.
			if err := shellinteg.Install(l.IntegrationDir); err == nil {
				argv, env, _ = shellinteg.Inject(l.IntegrationDir, path, argv, env, home)
			}
		}
		return Program{Path: path, Argv: argv, Dir: dir, Env: env}, nil
	}
	path, err := lookPath(l.Argv[0], env)
	if err != nil {
		return Program{}, err
	}
	return Program{Path: path, Argv: l.Argv, Dir: dir, Env: env}, nil
}

// LoginShell returns the user's shell: the user database's entry when it is an executable, else
// $SHELL from env when it is one, else /bin/sh.
func LoginShell(env []string) string {
	if sh := userShell(); sh != "" && isExecutable(sh) {
		return sh
	}
	if sh := lookupEnv(env, "SHELL"); sh != "" && isExecutable(sh) {
		return sh
	}
	return "/bin/sh"
}

func isExecutable(path string) bool {
	fi, err := os.Stat(path)
	return err == nil && !fi.IsDir() && fi.Mode()&0o111 != 0
}

// lookPath resolves a program name with the PATH of env (not the engine's own).
func lookPath(name string, env []string) (string, error) {
	if strings.Contains(name, "/") {
		return name, nil
	}
	for _, dir := range filepath.SplitList(lookupEnv(env, "PATH")) {
		p := filepath.Join(dir, name)
		if isExecutable(p) {
			return p, nil
		}
	}
	return "", fmt.Errorf("%s: not found in PATH", name)
}

func lookupEnv(env []string, key string) string {
	for i := len(env) - 1; i >= 0; i-- {
		if k, v, ok := strings.Cut(env[i], "="); ok && k == key {
			return v
		}
	}
	return ""
}

// TerminalEnv returns env with the terminal variables set: TERM, COLORTERM, TERM_PROGRAM (when
// program is not empty), and LANG=C.UTF-8 when the character locale is not UTF-8; then extra, whose
// values win. Each variable appears once: the C library's getenv returns the first of two, so a
// value appended after another of the same name is never read.
//
// The locale is judged with extra applied. When it is not UTF-8, the inherited LANG, LC_ALL and
// LC_CTYPE go; LANG=C.UTF-8 takes their place unless extra names a locale, which then stands as
// the engine's user chose it.
func TerminalEnv(env []string, program string, extra map[string]string) []string {
	own := []string{"TERM=xterm-256color", "COLORTERM=truecolor"}
	if program != "" {
		own = append(own, "TERM_PROGRAM="+program)
	}
	drop := map[string]bool{"TERM": true, "COLORTERM": true, "TERM_PROGRAM": true, "TERM_PROGRAM_VERSION": true}
	out := make([]string, 0, len(env)+len(own)+len(extra)+1)
	for _, kv := range env {
		k, _, _ := strings.Cut(kv, "=")
		if _, set := extra[k]; !drop[k] && !set {
			out = append(out, kv)
		}
	}
	for _, kv := range own {
		k, _, _ := strings.Cut(kv, "=")
		if _, set := extra[k]; !set {
			out = append(out, kv)
		}
	}
	keys := make([]string, 0, len(extra))
	for k := range extra {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	added := make([]string, 0, len(keys))
	for _, k := range keys {
		added = append(added, k+"="+extra[k])
	}
	if !localeIsUTF8(append(slices.Clip(out), added...)) {
		out = removeKeys(out, "LANG", "LC_ALL", "LC_CTYPE")
		if !namesLocale(extra) {
			out = append(out, "LANG=C.UTF-8")
		}
	}
	return append(out, added...)
}

// namesLocale says whether extra sets one of the variables that choose the character locale.
func namesLocale(extra map[string]string) bool {
	for _, k := range []string{"LANG", "LC_ALL", "LC_CTYPE"} {
		if _, ok := extra[k]; ok {
			return true
		}
	}
	return false
}

func localeIsUTF8(env []string) bool {
	for _, k := range []string{"LC_ALL", "LC_CTYPE", "LANG"} {
		if v := lookupEnv(env, k); v != "" {
			v = strings.ToLower(v)
			return strings.Contains(v, "utf-8") || strings.Contains(v, "utf8")
		}
	}
	return false
}

func removeKeys(env []string, keys ...string) []string {
	out := env[:0]
	for _, kv := range env {
		k, _, _ := strings.Cut(kv, "=")
		keep := true
		for _, drop := range keys {
			if k == drop {
				keep = false
			}
		}
		if keep {
			out = append(out, kv)
		}
	}
	return out
}
