// keeperssh.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-30
//
// Purpose: spectashell-keeper on a host, driven over SSH (Docs/design/02-CONNECTIONS.md §3):
// running its commands — start a keeper for a terminal, list the keepers there, list its serial
// ports — and attaching to one — or joining it to watch (2026-10-26) — the keeper protocol carried
// by an exec channel running `spectashell-keeper attach <id>` (or `join <id>`), with the
// connection's agent forwarded to it when the user forwards it to the host (Attach). What the
// commands read and print is the program's (engine/host/hostkeeper).
//
// Notes:
// - Split from hostkeeper on 2026-10-29, when the keeper program went to the engine's repository
//   (Docs/design/01-DESIGN.md §3.2): the program does not link SSH, so its sources hold none.
// - Commands name the binary through $HOME inside `sh -c '…'`, with the build and keeper id checked
//   to be plain characters (hostkeeper.IsPlain), so no quoting of a path is needed and the user's
//   login shell does not matter.
// - RelayPages runs the program's relay of a device's page commands (pages/relay.go) for as long
//   as the connection lasts.
// - A build's program may be gone from the host after the connection put it there: another
//   device's app of an earlier build removed its folder, seeing no keeper of that build run (the
//   Mac's own app, 2026-10-25, its attach failing with "No such file or directory"), or the user
//   did. The command line then says so in words of its own (GoneError), and each command puts the
//   program back (Program.Restore) and runs once more.
// - A listing carries the ends of the keepers that ended there (Ended, Docs/KEEPER.md §7), so a
//   device whose shell is gone says how it ended and who closed it (EndOf).

package keeperssh

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"sync"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/spectashell-keeper/host/console"
	"github.com/kennss/spectashell-keeper/host/hostkeeper"
	"github.com/kennss/spectashell-keeper/host/pages"
	"github.com/kennss/spectashell-keeper/keeper"
)

// EndOf is keeper id's end in listed; for a keeper still there whose program ended, an end with
// only that exit (no How, no time); nil when it left no word.
func EndOf(listed hostkeeper.ListAnswer, id string) *keeper.End {
	for i := range listed.Ended {
		if listed.Ended[i].KeeperID == id {
			return &listed.Ended[i]
		}
	}
	for _, k := range listed.Keepers {
		if k.KeeperID == id && k.Exited && k.Exit != nil {
			return &keeper.End{Version: keeper.Version, KeeperID: id, Exit: k.Exit}
		}
	}
	return nil
}

// Runner opens exec channels on a host: an SSH connection.
type Runner interface {
	NewSession() (*ssh.Session, error)
}

// GoneError says a build's program is not on the host: it was removed after it was put there.
type GoneError struct {
	Build string
}

func (e *GoneError) Error() string { return "spectashell-keeper " + e.Build + " is not on the host" }

// Program is the keeper program of one build on a host.
type Program struct {
	Build string
	// Restore puts it back on the host (install.Ensure) when a command finds it gone; nil: it is
	// not put back. It may be called by several commands at once.
	Restore func() error
}

// again runs try, and once more after the program is put back when try found it gone.
func again[T any](p Program, try func() (T, error)) (T, error) {
	v, err := try()
	var gone *GoneError
	if err == nil || p.Restore == nil || !errors.As(err, &gone) {
		return v, err
	}
	if err := p.Restore(); err != nil {
		var none T
		return none, err
	}
	return try()
}

// command is the keeper's command line for build, run by sh. When the program is not there, it
// says so in GoneError's words and fails, which failure reads.
func command(build string, args ...string) (string, error) {
	if !hostkeeper.IsPlain(build) {
		return "", fmt.Errorf("the build %q cannot name a folder", build)
	}
	for _, a := range args {
		if !hostkeeper.IsPlain(a) {
			return "", fmt.Errorf("%q cannot go on a command line", a)
		}
	}
	return `sh -c 'k="$HOME/.local/share/spectashell/` + build + `/spectashell-keeper"; ` +
		`[ -x "$k" ] || { echo "` + (&GoneError{Build: build}).Error() + `" >&2; exit 127; }; ` +
		`exec "$k" ` + strings.Join(args, " ") + `'`, nil
}

// failure is the error of a command of build's that failed with err, having written stderr: the
// program's own words, a GoneError when it was not there, else err.
func failure(build, stderr string, err error) error {
	msg := strings.TrimSpace(stderr)
	switch {
	case msg == (&GoneError{Build: build}).Error():
		return &GoneError{Build: build}
	case msg != "":
		return errors.New(msg)
	}
	return err
}

// Start starts a keeper on the host for req and returns its id.
func Start(r Runner, p Program, req hostkeeper.StartRequest) (string, error) {
	return again(p, func() (string, error) { return start(r, p.Build, req) })
}

func start(r Runner, build string, req hostkeeper.StartRequest) (string, error) {
	cmd, err := command(build, "start")
	if err != nil {
		return "", err
	}
	in, err := json.Marshal(req)
	if err != nil {
		return "", err
	}
	out, runErr := run(r, build, cmd, in)
	var answer hostkeeper.StartAnswer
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
func List(r Runner, p Program) (hostkeeper.ListAnswer, error) {
	return again(p, func() (hostkeeper.ListAnswer, error) {
		cmd, err := command(p.Build, "list")
		if err != nil {
			return hostkeeper.ListAnswer{}, err
		}
		out, err := run(r, p.Build, cmd, nil)
		if err != nil {
			return hostkeeper.ListAnswer{}, err
		}
		return ParseList(out)
	})
}

// Push runs `spectashell-keeper push <command> <args>` with input on its standard input, and
// returns what it printed (Docs/design/08-PUSH.md §3.2).
func Push(r Runner, p Program, verb string, args []string, input []byte) ([]byte, error) {
	return again(p, func() ([]byte, error) {
		cmd, err := command(p.Build, append([]string{"push", verb}, args...)...)
		if err != nil {
			return nil, err
		}
		return run(r, p.Build, cmd, input)
	})
}

// SerialPorts lists the host's serial ports (Docs/design/02-CONNECTIONS.md §6), as
// `spectashell-keeper serial-ports` prints them.
func SerialPorts(r Runner, p Program) ([]console.Found, error) {
	return again(p, func() ([]console.Found, error) {
		cmd, err := command(p.Build, "serial-ports")
		if err != nil {
			return nil, err
		}
		out, err := run(r, p.Build, cmd, nil)
		if err != nil {
			return nil, err
		}
		var answer struct {
			Ports []console.Found `json:"ports"`
		}
		if err := json.Unmarshal(out, &answer); err != nil {
			return nil, fmt.Errorf("the keeper listed the serial ports as %q", out)
		}
		return answer.Ports, nil
	})
}

// ParseList reads what `spectashell-keeper list` printed: its own answer, or the listing key's forced
// command's (sshc.ListingCommand).
func ParseList(out []byte) (hostkeeper.ListAnswer, error) {
	var answer hostkeeper.ListAnswer
	if err := json.Unmarshal(out, &answer); err != nil {
		return hostkeeper.ListAnswer{}, fmt.Errorf("the keeper listed %q", out)
	}
	if answer.Error != "" {
		return answer, errors.New(answer.Error)
	}
	return answer, nil
}

// Attach connects to keeper id on the host, taking it over from whoever held it. done is called
// once the link is closed (the connection's release, sshc.Pool), or at once when it fails.
//
// forward, when not nil, forwards the connection's agent to the relay's session (sshc's
// Client.ForwardAgentTo): the relay then points the keeper's agent link at it for as long as it
// holds the keeper (`attach <id> --agent`, keeper.PointAgent). A host that refuses forwarding gets
// the plain attach.
func Attach(r Runner, p Program, id string, done func(), forward func(*ssh.Session) error) (*keeper.Conn, error) {
	return relay(r, p, "attach", id, done, forward)
}

// Join connects to keeper id on the host to watch, taking nothing from whoever holds it
// (Docs/KEEPER.md §2.1); keeper.ErrCannotJoin for a keeper from a build before joining. done is as
// Attach's.
func Join(r Runner, p Program, id string, done func()) (*keeper.Conn, error) {
	return relay(r, p, "join", id, done, nil)
}

// relay runs the program's relay how ("attach" or "join") to keeper id, and connects through it.
func relay(r Runner, p Program, how, id string, done func(), forward func(*ssh.Session) error) (*keeper.Conn, error) {
	conn, err := again(p, func() (*keeper.Conn, error) { return attach(r, p.Build, how, id, done, forward) })
	if err != nil {
		done()
	}
	return conn, err
}

// attach is one attempt at relay; done is the channel's only once it is attached.
func attach(r Runner, build, how, id string, done func(), forward func(*ssh.Session) error) (*keeper.Conn, error) {
	s, err := r.NewSession()
	if err != nil {
		return nil, err
	}
	args := []string{how, id}
	if forward != nil && forward(s) == nil {
		args = append(args, hostkeeper.AgentFlag)
	}
	cmd, err := command(build, args...)
	if err != nil {
		s.Close()
		return nil, err
	}
	in, err := s.StdinPipe()
	if err != nil {
		s.Close()
		return nil, err
	}
	out, err := s.StdoutPipe()
	if err != nil {
		s.Close()
		return nil, err
	}
	var stderr bytes.Buffer
	s.Stderr = &stderr
	if err := s.Start(cmd); err != nil {
		s.Close()
		return nil, err
	}
	ch := &channel{Reader: out, in: in, session: s, done: done}
	conn, err := keeper.NewConn(ch) // which closes ch when it fails
	if err == nil && !ch.attach() {
		err = errors.New("keeper: no Hello in time") // closed by NewConn's timer as it succeeded
	}
	if err != nil {
		// Its standard error is read once the session has ended, as the session writes it until then.
		var exit *ssh.ExitError
		if errors.As(s.Wait(), &exit) && how == "join" && exit.ExitStatus() == hostkeeper.ExitCannotJoin {
			return nil, keeper.ErrCannotJoin
		}
		return nil, failure(build, stderr.String(), err)
	}
	return conn, nil
}

// channel is an exec channel's standard input and output as one stream.
type channel struct {
	io.Reader
	in      io.WriteCloser
	session *ssh.Session
	done    func()

	mu       sync.Mutex
	attached bool
	closed   bool
}

func (c *channel) Write(b []byte) (int, error) { return c.in.Write(b) }

// attach marks the link made: closing it lets go of the connection from now on. False: it was
// closed already.
func (c *channel) attach() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closed {
		return false
	}
	c.attached = true
	return true
}

// Close ends the channel: attach on the host sees its input end and lets go of the keeper.
func (c *channel) Close() error {
	c.mu.Lock()
	if c.closed {
		c.mu.Unlock()
		return nil
	}
	c.closed = true
	release := c.attached
	c.mu.Unlock()
	c.in.Close()
	c.session.Close()
	if release {
		c.done()
	}
	return nil
}

// run runs build's command cmd with input and returns its standard output.
func run(r Runner, build, cmd string, input []byte) ([]byte, error) {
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
		return stdout.Bytes(), failure(build, stderr.String(), err)
	}
	return stdout.Bytes(), nil
}

// RelayPages runs the relay of device name's page commands on the host (`spectashell-keeper
// pages-relay <name>`, Docs/design/05-WINDOWS.md §3) and answers its requests with handle until the
// channel ends — the connection did. ready is called with the relay's socket once it listens.
func RelayPages(r Runner, p Program, name string, handle pages.Handler, ready func(socket string)) error {
	_, err := again(p, func() (struct{}, error) { return struct{}{}, relayPages(r, p.Build, name, handle, ready) })
	return err
}

func relayPages(r Runner, build, name string, handle pages.Handler, ready func(socket string)) error {
	cmd, err := command(build, "pages-relay", name)
	if err != nil {
		return err
	}
	s, err := r.NewSession()
	if err != nil {
		return err
	}
	defer s.Close()
	in, err := s.StdinPipe()
	if err != nil {
		return err
	}
	out, err := s.StdoutPipe()
	if err != nil {
		return err
	}
	var stderr bytes.Buffer
	s.Stderr = &stderr
	if err := s.Start(cmd); err != nil {
		return err
	}
	err = pages.ServeRelay(out, in, handle, ready)
	in.Close()
	// Its standard error is read once the program has ended, as the session writes it until then.
	_ = s.Wait()
	if err != nil {
		return failure(build, stderr.String(), err)
	}
	return nil
}
