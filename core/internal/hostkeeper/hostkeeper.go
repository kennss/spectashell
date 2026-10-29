// hostkeeper.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-29
//
// Purpose: sdterm-keeper on a host, driven over SSH (Docs/DESIGN.md §5.3): what its start and list
// commands read and print, and running them — start a keeper for a terminal, list the keepers
// there with the host's boot, and attach to one — or join it to watch (2026-10-26) — the keeper
// protocol carried by an exec channel running `sdterm-keeper attach <id>` (or `join <id>`), with
// the connection's agent forwarded to it when the user forwards it to the host (Attach).
//
// Notes:
// - The binary is at ~/.local/share/sdterm/<build>/sdterm-keeper (install.Ensure). Commands name
//   it through $HOME inside `sh -c '…'`, with the build and keeper id checked to be plain
//   characters, so no quoting of a path is needed and the user's login shell does not matter.
// - The program's types are here so the keeper program (cmd/sdterm-keeper) and the core agree on
//   them in one place; so is reading a folder of keepers (ListFolder), which the program does for
//   its host and the core for the Mac's own local shells.
// - RelayPages runs the program's relay of a device's page commands (pages/relay.go) for as long
//   as the connection lasts.
// - A build's program may be gone from the host after the connection put it there: another
//   device's app of an earlier build removed its folder, seeing no keeper of that build run (the
//   Mac's own app, 2026-10-25, its attach failing with "No such file or directory"), or the user
//   did. The command line then says so in words of its own (GoneError), and each command puts the
//   program back (Program.Restore) and runs once more.
// - A listing carries the ends of the keepers that ended there (Ended, Docs/KEEPER.md §7), so a
//   device whose shell is gone says how it ended and who closed it.
// - BuildsInUse is what the installer keeps (install.removeOld): the builds of the keepers here,
//   and of every program of this user running from the installer's folder — an attach, a relay,
//   another device's connection's commands — since a keeper's build alone left those out.

package hostkeeper

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"

	"golang.org/x/crypto/ssh"

	"github.com/kennss/sdTerm/core/internal/hostboot"
	"github.com/kennss/sdTerm/core/internal/pages"
	"github.com/kennss/sdTerm/core/internal/procs"
	"github.com/kennss/sdTerm/engine/keeper"
	"github.com/kennss/sdTerm/engine/paneinfo"
)

// Itself, as the first word of a program a keeper runs, names the keeper program on that machine
// (KeeperProgram): a console — `sdterm-keeper serial …`, `sdterm-keeper telnet …` (Docs/DESIGN.md
// §5.8) — runs from wherever that machine has it, which the app does not know.
const Itself = "sdterm-keeper"

// KeeperProgram is argv with Itself, as its first word, made path: the keeper program here.
func KeeperProgram(argv []string, path string) []string {
	if len(argv) == 0 || argv[0] != Itself {
		return argv
	}
	return append([]string{path}, argv[1:]...)
}

// StartRequest is what `sdterm-keeper start` reads: a terminal's program and how to hold it.
type StartRequest struct {
	// Argv is the program; empty: the user's login shell. A first word Itself is this keeper program.
	Argv []string `json:"argv,omitempty"`
	// Dir is its folder; empty: home.
	Dir string `json:"dir,omitempty"`
	// Env is added to the terminal's environment (LANG, TERM_PROGRAM_VERSION).
	Env map[string]string `json:"env,omitempty"`
	// TermProgram is TERM_PROGRAM ("sdTerm").
	TermProgram string `json:"term_program,omitempty"`
	// ShellIntegration injects the scripts into a login shell.
	ShellIntegration bool `json:"shell_integration,omitempty"`
	// Agent gives the terminal the keeper's agent link as SSH_AUTH_SOCK (keeper.AgentPath), which
	// each client attaching with the agent forwarded points at its own (Attach; added 2026-10-29).
	Agent bool `json:"agent,omitempty"`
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
	// Ended is how the keepers that ended there within 30 days ended (keeper.Ends, added
	// 2026-10-26), for a device to say what became of a shell it held.
	Ended []keeper.End `json:"ended,omitempty"`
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
	// After the list, which leaves an end for each keeper it found gone without one.
	answer.Ended = keeper.Ends(dir)
	return answer
}

// EndOf is keeper id's end in listed; for a keeper still there whose program ended, an end with
// only that exit (no How, no time); nil when it left no word.
func EndOf(listed ListAnswer, id string) *keeper.End {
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

var plain = regexp.MustCompile(`^[A-Za-z0-9._+-]+$`)

// Programs is the folder the installer puts the keeper program in on a host whose home is home, a
// folder for each build: <Programs>/<build>/sdterm-keeper (install.Ensure).
func Programs(home string) string {
	return filepath.Join(home, ".local", "share", "sdterm")
}

// BuildOf is the build whose program in home's Programs path is; "" when it is not one of them.
func BuildOf(home, path string) string {
	rest, ok := strings.CutPrefix(path, Programs(home)+string(filepath.Separator))
	if !ok {
		return ""
	}
	build, _, ok := strings.Cut(rest, string(filepath.Separator))
	if !ok || !plain.MatchString(build) {
		return ""
	}
	return build
}

// BuildsAnswer is what `sdterm-keeper builds` prints.
type BuildsAnswer struct {
	// Builds are those in use here, each once, sorted.
	Builds []string `json:"builds"`
	// Error says why what is in use cannot be known.
	Error string `json:"error,omitempty"`
}

// BuildsInUse is the builds whose folders the installer keeps on this host: those of the keepers
// in dir, and those whose program any process of this user runs from Programs.
func BuildsInUse(dir string) BuildsAnswer {
	home, err := os.UserHomeDir()
	if err != nil {
		return BuildsAnswer{Builds: []string{}, Error: err.Error()}
	}
	pids := procs.Mine()
	if pids == nil {
		return BuildsAnswer{Builds: []string{}, Error: "this user's processes cannot be listed"}
	}
	builds := []string{}
	for _, d := range keeper.List(dir) {
		if d.Build != "" {
			builds = append(builds, d.Build)
		}
	}
	for _, pid := range pids {
		if b := BuildOf(home, procs.Executable(pid)); b != "" {
			builds = append(builds, b)
		}
	}
	slices.Sort(builds)
	return BuildsAnswer{Builds: slices.Compact(builds)}
}

// GoneError says a build's program is not on the host: it was removed after it was put there.
type GoneError struct {
	Build string
}

func (e *GoneError) Error() string { return "sdterm-keeper " + e.Build + " is not on the host" }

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
	if !plain.MatchString(build) {
		return "", fmt.Errorf("the build %q cannot name a folder", build)
	}
	for _, a := range args {
		if !plain.MatchString(a) {
			return "", fmt.Errorf("%q cannot go on a command line", a)
		}
	}
	return `sh -c 'k="$HOME/.local/share/sdterm/` + build + `/sdterm-keeper"; ` +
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
func Start(r Runner, p Program, req StartRequest) (string, error) {
	return again(p, func() (string, error) { return start(r, p.Build, req) })
}

func start(r Runner, build string, req StartRequest) (string, error) {
	cmd, err := command(build, "start")
	if err != nil {
		return "", err
	}
	in, err := json.Marshal(req)
	if err != nil {
		return "", err
	}
	out, runErr := run(r, build, cmd, in)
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
func List(r Runner, p Program) (ListAnswer, error) {
	return again(p, func() (ListAnswer, error) {
		cmd, err := command(p.Build, "list")
		if err != nil {
			return ListAnswer{}, err
		}
		out, err := run(r, p.Build, cmd, nil)
		if err != nil {
			return ListAnswer{}, err
		}
		return ParseList(out)
	})
}

// SerialPort is a serial port as `sdterm-keeper serial-ports` prints it.
type SerialPort struct {
	Path string `json:"path"`
	Name string `json:"name,omitempty"`
}

// SerialPorts lists the host's serial ports (Docs/DESIGN.md §5.8).
func SerialPorts(r Runner, p Program) ([]SerialPort, error) {
	return again(p, func() ([]SerialPort, error) {
		cmd, err := command(p.Build, "serial-ports")
		if err != nil {
			return nil, err
		}
		out, err := run(r, p.Build, cmd, nil)
		if err != nil {
			return nil, err
		}
		var answer struct {
			Ports []SerialPort `json:"ports"`
		}
		if err := json.Unmarshal(out, &answer); err != nil {
			return nil, fmt.Errorf("the keeper listed the serial ports as %q", out)
		}
		return answer.Ports, nil
	})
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

// AgentFlag is attach's word for a relay whose session the agent is forwarded to: it points the
// keeper's agent link at it (SSH_AUTH_SOCK) while it holds the keeper.
const AgentFlag = "--agent"

// exitCannotJoin is `sdterm-keeper join`'s exit status for a keeper that cannot be joined.
const exitCannotJoin = 3

// attach is one attempt at relay; done is the channel's only once it is attached.
func attach(r Runner, build, how, id string, done func(), forward func(*ssh.Session) error) (*keeper.Conn, error) {
	s, err := r.NewSession()
	if err != nil {
		return nil, err
	}
	args := []string{how, id}
	if forward != nil && forward(s) == nil {
		args = append(args, AgentFlag)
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
		if errors.As(s.Wait(), &exit) && how == "join" && exit.ExitStatus() == exitCannotJoin {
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

// RelayPages runs the relay of device name's page commands on the host (`sdterm-keeper
// pages-relay <name>`, Docs/DESIGN.md §6.1.2) and answers its requests with handle until the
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
