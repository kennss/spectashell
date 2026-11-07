// install.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-11-07
//
// Purpose: putting spectashell-keeper on a host (Docs/design/02-CONNECTIONS.md §3), as
// SiliconDesk's SessionInstaller puts its session there: `uname` for the system and machine, the
// matching binary from the app's keepers (gzipped) sent over an exec channel's standard input into
// ~/.local/share/spectashell/<build>/, written under a temporary name, its SHA-256 compared with
// the app's binary's, renamed into place, its `version` checked, then a `.complete` marker. A build
// already complete there is used as it is.
//
// Notes:
// - Every command runs in `sh -c`, so the user's login shell (fish, tcsh) does not matter.
// - The binary goes gzipped when the host has gzip, which nearly every one does (a NAS included),
//   else as it is.
// - Older builds' folders are removed once nothing runs from them: the new program's `builds`
//   names the builds of the keepers there and of every program of the user's running from these
//   folders (hostkeeper.BuildsInUse), and every other folder goes. Until 2026-10-26 it was the
//   keepers' builds alone (`list`), and a device whose app is of another build lost the program
//   its connection ran — its attach and relay ran from it, its keepers from an earlier build's —
//   at the next install by another device (the Mac's, 2026-10-25). A build name is checked to be
//   plain characters before it reaches a command; a name that is not leaves the folders as they
//   are.
// - The link `current` beside the builds names the build last put to use there, by whichever
//   device: the listing key's forced command runs the keeper program through it
//   (sshc.ListingCommand), since that line outlives any one build. It is a build's folder name,
//   relative, made anew with `ln -sfn`; the folder it names is kept by removeOld, which keeps this
//   build's.
// - The SHA-256 is compared on the host (sha256sum, else shasum, 2026-10-29), so a keeper damaged
//   on its way is never run or kept; it guards the transfer, not the account: whoever can write to
//   ~/.local/share can change the keeper after it is checked, and is that user already.
// - A Mac host is sent an app bundle, spectashell-keeper.app, in a gzipped tar (Package), unpacked
//   beside the link spectashell-keeper to its executable, so every path that names the program
//   (attach, the relay, `current/spectashell-keeper`) still does (2026-11-07): macOS keeps a privacy
//   grant for a bundle by its id across builds, and for a lone binary by its path, which is new at
//   every build (02-CONNECTIONS.md §1). Its SHA-256 is the tar's as sent; tar unpacks it without
//   gzip, which every Mac has anyway.
// - Systems: Linux x86_64 and aarch64, macOS arm64 and x86_64. Any other is an error that names it,
//   and names the app as its user knows it, SpectaShell (it said "sdTerm" until 2026-10-27).

package install

import (
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"golang.org/x/crypto/ssh"
)

// Runner runs a command on the host: the connection's NewSession, wrapped for tests.
type Runner interface {
	NewSession() (*ssh.Session, error)
}

// Keeper is spectashell-keeper on a host.
type Keeper struct {
	// Path is the binary's absolute path there.
	Path string
	// System is "linux-amd64", "darwin-arm64"…
	System string
	// Installed says Ensure put it there now; false: it was there already.
	Installed bool
}

// plain is what a build's name may hold to reach a command line.
var plain = regexp.MustCompile(`^[A-Za-z0-9._+-]+$`)

// Ensure puts build's keeper on the host unless it is there already, and returns it. keepers is
// the folder of the app's keepers, as Package names them.
func Ensure(r Runner, keepers, build string) (Keeper, error) {
	if !plain.MatchString(build) {
		return Keeper{}, fmt.Errorf("the build %q cannot name a folder", build)
	}
	probe, err := run(r, `sh -c 'uname -s; uname -m; printf "%s\n" "$HOME"; `+
		`d="$HOME/.local/share/spectashell/`+build+`"; `+
		`if [ -f "$d/.complete" ] && [ -x "$d/spectashell-keeper" ]; then "$d/spectashell-keeper" version; `+
		`ln -sfn "`+build+`" "$HOME/.local/share/spectashell/current"; else echo none; fi; `+
		`command -v gzip >/dev/null 2>&1 && echo gzip || echo plain'`, nil)
	if err != nil {
		return Keeper{}, fmt.Errorf("looking at the host: %w", err)
	}
	lines := strings.Split(strings.TrimSpace(probe), "\n")
	if len(lines) < 5 {
		return Keeper{}, fmt.Errorf("the host answered %q", probe)
	}
	system, err := systemOf(lines[0], lines[1])
	if err != nil {
		return Keeper{}, err
	}
	home := lines[2]
	if !strings.HasPrefix(home, "/") {
		return Keeper{}, fmt.Errorf("the host's home is %q", home)
	}
	dir := home + "/.local/share/spectashell/" + build
	k := Keeper{Path: dir + "/spectashell-keeper", System: system}
	want := "spectashell-keeper " + build
	if lines[3] == want {
		return k, nil
	}
	if err := upload(r, filepath.Join(keepers, Package(system)), system, build, lines[4] == "gzip", want); err != nil {
		return Keeper{}, err
	}
	removeOld(r, k, build)
	k.Installed = true
	return k, nil
}

// systemOf names a host's system and machine as the binaries do.
func systemOf(kernel, machine string) (string, error) {
	var goos, goarch string
	switch kernel {
	case "Linux":
		goos = "linux"
	case "Darwin":
		goos = "darwin"
	}
	switch machine {
	case "x86_64", "amd64":
		goarch = "amd64"
	case "aarch64", "arm64":
		goarch = "arm64"
	}
	if goos == "" || goarch == "" {
		return "", fmt.Errorf("SpectaShell has no keeper for %s on %s", kernel, machine)
	}
	return goos + "-" + goarch, nil
}

// Package is the file of the app's keepers (the folder Ensure is given) for system: a Linux
// binary gzipped, a Mac app bundle in a gzipped tar.
func Package(system string) string {
	if isMac(system) {
		return "spectashell-keeper-" + system + ".app.tar.gz"
	}
	return "spectashell-keeper-" + system + ".gz"
}

func isMac(system string) bool { return strings.HasPrefix(system, "darwin-") }

// upload sends the keeper, checks that it arrived whole and that it runs as build's.
func upload(r Runner, pkg, system, build string, hostHasGzip bool, want string) error {
	data, err := os.ReadFile(pkg)
	if err != nil {
		return fmt.Errorf("the app has no keeper for this host: %w", err)
	}
	if isMac(system) {
		sum := sha256.Sum256(data)
		return placeBundle(r, data, hex.EncodeToString(sum[:]), build, want)
	}
	zr, err := gzip.NewReader(bytes.NewReader(data))
	if err != nil {
		return err
	}
	binary, err := io.ReadAll(zr)
	if err != nil {
		return err
	}
	sum := sha256.Sum256(binary)
	if !hostHasGzip {
		return place(r, binary, "cat", hex.EncodeToString(sum[:]), build, want)
	}
	return place(r, data, "gzip -dc", hex.EncodeToString(sum[:]), build, want)
}

// damaged is what the host says when the keeper it unpacked is not the one sent.
const damaged = "the keeper arrived damaged"

// place writes payload, unpacked by unpack, as build's keeper on the host, if the result's SHA-256
// is sum; then runs it, which must say want. A host with neither sha256sum nor shasum (a minimal
// busybox) is not refused: the keeper's own word for its build is then the only check.
func place(r Runner, payload []byte, unpack, sum, build, want string) error {
	out, err := run(r, `sh -c 'set -e; umask 077; d="$HOME/.local/share/spectashell/`+build+`"; mkdir -p "$d"; `+
		`t="$d/.spectashell-keeper.$$"; `+unpack+` > "$t"; chmod 700 "$t"; `+
		`if command -v sha256sum >/dev/null 2>&1; then h=$(sha256sum "$t"); `+
		`elif command -v shasum >/dev/null 2>&1; then h=$(shasum -a 256 "$t"); else h=""; fi; h=${h%% *}; `+
		`if [ -n "$h" ] && [ "$h" != "`+sum+`" ]; then rm -f "$t"; echo "`+damaged+`" >&2; exit 3; fi; `+
		`mv -f "$t" "$d/spectashell-keeper"; `+
		`"$d/spectashell-keeper" version; touch "$d/.complete"; ln -sfn "`+build+`" "$HOME/.local/share/spectashell/current"'`, payload)
	if err != nil {
		return fmt.Errorf("installing the keeper: %w", err)
	}
	if got := strings.TrimSpace(out); got != want {
		return fmt.Errorf("the installed keeper says %q, want %q", got, want)
	}
	return nil
}

// placeBundle unpacks tgz, a Mac's keeper bundle in a gzipped tar, as build's keeper on the host
// if the tar's SHA-256 is sum, links spectashell-keeper to its executable, and runs it, which must
// say want. A bundle already there (a build installed again) is replaced by a rename.
func placeBundle(r Runner, tgz []byte, sum, build, want string) error {
	out, err := run(r, `sh -c 'set -e; umask 077; d="$HOME/.local/share/spectashell/`+build+`"; mkdir -p "$d"; `+
		`t="$d/.spectashell-keeper.$$"; trap "rm -rf \"$t\" \"$t.tar.gz\"" EXIT; cat > "$t.tar.gz"; `+
		`if command -v shasum >/dev/null 2>&1; then h=$(shasum -a 256 "$t.tar.gz"); `+
		`elif command -v sha256sum >/dev/null 2>&1; then h=$(sha256sum "$t.tar.gz"); else h=""; fi; h=${h%% *}; `+
		`if [ -n "$h" ] && [ "$h" != "`+sum+`" ]; then echo "`+damaged+`" >&2; exit 3; fi; `+
		`mkdir "$t"; tar -xzf "$t.tar.gz" -C "$t"; rm -rf "$d/spectashell-keeper.app"; mv "$t/spectashell-keeper.app" "$d/"; `+
		`ln -sfn spectashell-keeper.app/Contents/MacOS/spectashell-keeper "$d/spectashell-keeper"; `+
		`"$d/spectashell-keeper" version; touch "$d/.complete"; ln -sfn "`+build+`" "$HOME/.local/share/spectashell/current"'`, tgz)
	if err != nil {
		return fmt.Errorf("installing the keeper: %w", err)
	}
	if got := strings.TrimSpace(out); got != want {
		return fmt.Errorf("the installed keeper says %q, want %q", got, want)
	}
	return nil
}

// removeOld removes the folders of builds nothing runs from; any trouble leaves them.
func removeOld(r Runner, k Keeper, build string) {
	out, err := run(r, `sh -c '"$HOME/.local/share/spectashell/`+build+`/spectashell-keeper" builds'`, nil)
	if err != nil {
		return
	}
	var inUse struct {
		Builds []string `json:"builds"`
		Error  string   `json:"error"`
	}
	if json.Unmarshal([]byte(out), &inUse) != nil || inUse.Error != "" {
		return // what runs is not known
	}
	keep := []string{build, "current"}
	for _, b := range inUse.Builds {
		if !plain.MatchString(b) {
			return
		}
		keep = append(keep, b)
	}
	_, _ = run(r, `sh -c 'cd "$HOME/.local/share/spectashell" || exit 0; for b in */; do b=${b%/}; [ -d "$b" ] || continue; `+
		`case " `+strings.Join(keep, " ")+` " in *" $b "*) ;; *) rm -rf "./$b";; esac; done'`, nil)
}

// run runs command with input on its standard input and returns its standard output.
func run(r Runner, command string, input []byte) (string, error) {
	s, err := r.NewSession()
	if err != nil {
		return "", err
	}
	defer s.Close()
	if input != nil {
		s.Stdin = bytes.NewReader(input)
	}
	var stdout, stderr bytes.Buffer
	s.Stdout, s.Stderr = &stdout, &stderr
	if err := s.Run(command); err != nil {
		msg := strings.TrimSpace(stderr.String())
		if msg == "" {
			return "", err
		}
		return "", errors.New(msg)
	}
	return stdout.String(), nil
}
