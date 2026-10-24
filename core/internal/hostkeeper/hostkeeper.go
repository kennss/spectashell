// hostkeeper.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-25
//
// Purpose: sdterm-keeper on a host, driven over SSH (Docs/DESIGN.md §5.3): what its start and list
// commands read and print, and running them — start a keeper for a terminal, list the keepers
// there with the host's boot, and attach to one, the keeper protocol carried by an exec channel
// running `sdterm-keeper attach <id>`.
//
// Notes:
// - The binary is at ~/.local/share/sdterm/<build>/sdterm-keeper (install.Ensure). Commands name
//   it through $HOME inside `sh -c '…'`, with the build and keeper id checked to be plain
//   characters, so no quoting of a path is needed and the user's login shell does not matter.
// - The program's types are here so the keeper program (cmd/sdterm-keeper) and the core agree on
//   them in one place; so is reading a folder of keepers (ListFolder), which the program does for
//   its host and the core for the Mac's own local shells.

package hostkeeper

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"regexp"
	"strings"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/sdTerm/core/internal/hostboot"
	"github.com/kennss/sdTerm/engine/keeper"
	"github.com/kennss/sdTerm/engine/paneinfo"
)

// StartRequest is what `sdterm-keeper start` reads: a terminal's program and how to hold it.
type StartRequest struct {
	// Argv is the program; empty: the user's login shell.
	Argv []string `json:"argv,omitempty"`
	// Dir is its folder; empty: home.
	Dir string `json:"dir,omitempty"`
	// Env is added to the terminal's environment (LANG, TERM_PROGRAM_VERSION).
	Env map[string]string `json:"env,omitempty"`
	// TermProgram is TERM_PROGRAM ("sdTerm").
	TermProgram string `json:"term_program,omitempty"`
	// ShellIntegration injects the scripts into a login shell.
	ShellIntegration bool `json:"shell_integration,omitempty"`
	Columns          int  `json:"columns,omitempty"`
	Rows             int  `json:"rows,omitempty"`
	// Meta is what the keeper remembers and describes itself with.
	Meta keeper.Meta `json:"meta"`
}

// StartAnswer is what start prints.
type StartAnswer struct {
	KeeperID string `json:"keeper_id,omitempty"`
	Error    string `json:"error,omitempty"`
}

// ListAnswer is what `sdterm-keeper list` prints.
type ListAnswer struct {
	// Boot changes with every restart of the host.
	Boot    string   `json:"boot"`
	Keepers []Listed `json:"keepers"`
	// Error says why the keepers' folder cannot be used.
	Error string `json:"error,omitempty"`
	// Home is the login's home folder, for the app to write folders from ~ (added 2026-10-25: a
	// listing made with the listing key reads nothing else of the host).
	Home string `json:"home,omitempty"`
}

// Listed is one keeper as list prints it: its description, and what runs in its shell now.
type Listed struct {
	keeper.Description
	// Program is the program in front of the keeper's terminal now, as its command line ("btop");
	// the shell's name at its prompt; empty when it ended or could not be read, and from a keeper
	// program before 2026-10-23. Read when listed, not kept: a shell no client holds changes too.
	Program string `json:"program,omitempty"`
}

// ListFolder lists the keepers in dir as `sdterm-keeper list` prints them, with this machine's boot
// and what runs in each shell now, without connecting to any (connecting would take it over).
func ListFolder(dir string) ListAnswer {
	answer := ListAnswer{Boot: hostboot.ID(), Keepers: []Listed{}}
	if home, err := os.UserHomeDir(); err == nil {
		answer.Home = home
	}
	reader := paneinfo.NewReader()
	for _, d := range keeper.List(dir) {
		listed := Listed{Description: d}
		if !d.Exited {
			// What runs there now, so the user can tell two shells in one folder apart.
			if info, err := reader.Read(d.PID, d.Meta.Directory); err == nil {
				listed.Program = info.Program
			}
		}
		answer.Keepers = append(answer.Keepers, listed)
	}
	return answer
}

// Runner opens exec channels on a host: an SSH connection.
type Runner interface {
	NewSession() (*ssh.Session, error)
}

var plain = regexp.MustCompile(`^[A-Za-z0-9._+-]+$`)

// command is the keeper's command line for build, run by sh.
func command(build string, args ...string) (string, error) {
	if !plain.MatchString(build) {
		return "", fmt.Errorf("the build %q cannot name a folder", build)
	}
	for _, a := range args {
		if !plain.MatchString(a) {
			return "", fmt.Errorf("%q cannot go on a command line", a)
		}
	}
	return `sh -c 'exec "$HOME/.local/share/sdterm/` + build + `/sdterm-keeper" ` + strings.Join(args, " ") + `'`, nil
}

// Start starts a keeper on the host for req and returns its id.
func Start(r Runner, build string, req StartRequest) (string, error) {
	cmd, err := command(build, "start")
	if err != nil {
		return "", err
	}
	in, err := json.Marshal(req)
	if err != nil {
		return "", err
	}
	out, runErr := run(r, cmd, in)
	var answer StartAnswer
	if err := json.Unmarshal(out, &answer); err != nil {
		if runErr != nil {
			return "", runErr
		}
		return "", fmt.Errorf("the keeper answered %q", out)
	}
	if answer.Error != "" {
		return "", errors.New(answer.Error)
	}
	if !keeper.ValidID(answer.KeeperID) {
		return "", fmt.Errorf("the keeper answered the id %q", answer.KeeperID)
	}
	return answer.KeeperID, nil
}

// List lists the host's keepers, without taking any over.
func List(r Runner, build string) (ListAnswer, error) {
	cmd, err := command(build, "list")
	if err != nil {
		return ListAnswer{}, err
	}
	out, err := run(r, cmd, nil)
	if err != nil {
		return ListAnswer{}, err
	}
	return ParseList(out)
}

// ParseList reads what `sdterm-keeper list` printed: its own answer, or the listing key's forced
// command's (sshc.ListingCommand).
func ParseList(out []byte) (ListAnswer, error) {
	var answer ListAnswer
	if err := json.Unmarshal(out, &answer); err != nil {
		return ListAnswer{}, fmt.Errorf("the keeper listed %q", out)
	}
	if answer.Error != "" {
		return answer, errors.New(answer.Error)
	}
	return answer, nil
}

// Attach connects to keeper id on the host, taking it over from whoever held it. done is called
// once the link is closed (the connection's release, sshc.Pool).
func Attach(r Runner, build, id string, done func()) (*keeper.Conn, error) {
	cmd, err := command(build, "attach", id)
	if err != nil {
		done()
		return nil, err
	}
	s, err := r.NewSession()
	if err != nil {
		done()
		return nil, err
	}
	in, err := s.StdinPipe()
	if err != nil {
		s.Close()
		done()
		return nil, err
	}
	out, err := s.StdoutPipe()
	if err != nil {
		s.Close()
		done()
		return nil, err
	}
	var stderr bytes.Buffer
	s.Stderr = &stderr
	if err := s.Start(cmd); err != nil {
		s.Close()
		done()
		return nil, err
	}
	conn, err := keeper.NewConn(&channel{Reader: out, in: in, session: s, done: done})
	if err != nil {
		if msg := strings.TrimSpace(stderr.String()); msg != "" {
			return nil, errors.New(msg)
		}
		return nil, err
	}
	return conn, nil
}

// channel is an exec channel's standard input and output as one stream.
type channel struct {
	io.Reader
	in      io.WriteCloser
	session *ssh.Session
	done    func()
	closed  bool
}

func (c *channel) Write(b []byte) (int, error) { return c.in.Write(b) }

// Close ends the channel: attach on the host sees its input end and lets go of the keeper.
func (c *channel) Close() error {
	if c.closed {
		return nil
	}
	c.closed = true
	c.in.Close()
	c.session.Close()
	c.done()
	return nil
}

func run(r Runner, cmd string, input []byte) ([]byte, error) {
	s, err := r.NewSession()
	if err != nil {
		return nil, err
	}
	defer s.Close()
	if input != nil {
		s.Stdin = bytes.NewReader(input)
	}
	var stdout, stderr bytes.Buffer
	s.Stdout, s.Stderr = &stdout, &stderr
	if err := s.Run(cmd); err != nil {
		if msg := strings.TrimSpace(stderr.String()); msg != "" {
			return stdout.Bytes(), errors.New(msg)
		}
		return stdout.Bytes(), err
	}
	return stdout.Bytes(), nil
}
