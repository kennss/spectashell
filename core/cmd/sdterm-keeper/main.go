// main.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-26
//
// Purpose: sdterm-keeper, the program that holds a shell (Docs/DESIGN.md §5.1, §5.3; the keeper
// itself is the engine's, engine/keeper). The Mac app carries it for its local shells; the core
// puts it on hosts that allow it and drives it there over SSH exec channels.
//
// Usage:
//   sdterm-keeper keep         the keeper itself: a keeper.Config on standard input (keeper.Main)
//   sdterm-keeper start        a StartRequest (JSON) on standard input; starts a keeper for it in a
//                              session of its own and prints {"keeper_id": …} — or {"error": …}
//   sdterm-keeper attach <id>  copies standard input and output to that keeper's socket, unchanged:
//                              the keeper protocol travels through an exec channel
//   sdterm-keeper list         prints {"boot": …, "keepers": [descriptions]} without connecting to
//                              any keeper (connecting would take it over)
//   sdterm-keeper version      prints "sdterm-keeper <build>", for the installer
//   sdterm-keeper builds       prints {"builds": […]}: the builds a keeper here, or any other
//                              program of this user's, runs from, whose folders the installer keeps
//                              (hostkeeper.BuildsInUse)
//   sdterm-keeper page <cmd>   a coding agent's command to the page beside its shell in SpectaShell
//                              (core/internal/pages, cli.go; Docs/DESIGN.md §6.1.2)
//   sdterm-keeper mcp          the same commands as an MCP server on standard input and output
//   sdterm-keeper pages-relay <device>
//                              run by the core over an exec channel: the device's socket for page
//                              commands on this host, passed through the channel (pages/relay.go)
//
// Notes:
// - build is set at link time (-ldflags "-X main.build=…") by scripts/build-keeper.sh.
// - The keepers' folder is the engine's keeper.Place: /tmp/sdterm-<uid>/keepers on Linux,
//   ~/Library/Application Support/sdTerm/keepers on macOS, or SDTERM_RUNTIME_DIR; it must be the
//   user's own, or nothing starts (§5.3).
// - start prepares the program as the Mac app's core does for a local shell (termhost.Prepare):
//   the login shell with the terminal's variables, LANG from the request, and shell integration,
//   whose scripts it writes beside this binary (shell-integration/), from the binary itself.
// - start puts the new keeper's id in the shell's environment (SDTERM_KEEPER_ID), so a page
//   command run in it, or in a program the shell started and its parents no longer lead to (a
//   tmux server), finds its shell (pages/shell.go).
// - boot is what changes when the host restarts (Linux's boot_id, the Mac's kern.boottime;
//   core/internal/hostboot), so the app can tell keepers that ended with a restart from keepers
//   that were closed (§5.3).

package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"time"

	"github.com/kennss/sdTerm/core/internal/hostboot"
	"github.com/kennss/sdTerm/core/internal/hostkeeper"
	"github.com/kennss/sdTerm/core/internal/pages"
	"github.com/kennss/sdTerm/engine/keeper"
	"github.com/kennss/sdTerm/engine/termhost"
)

// The program's messages are hostkeeper's, so the core reads exactly what is printed here.
type (
	StartRequest = hostkeeper.StartRequest
	StartAnswer  = hostkeeper.StartAnswer
	ListAnswer   = hostkeeper.ListAnswer
)

var build = "dev"

// place is where this host's keepers are.
var place = keeper.Place{TempName: "sdterm", AppSupportName: "sdTerm", Override: "SDTERM_RUNTIME_DIR"}

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	switch os.Args[1] {
	case "keep":
		os.Exit(keeper.Main())
	case "start":
		answer := start(os.Stdin)
		_ = json.NewEncoder(os.Stdout).Encode(answer)
		if answer.Error != "" {
			os.Exit(1)
		}
	case "attach":
		if len(os.Args) != 3 {
			usage()
		}
		if err := attach(os.Args[2], os.Stdin, os.Stdout); err != nil {
			fmt.Fprintln(os.Stderr, "sdterm-keeper attach:", err)
			os.Exit(1)
		}
	case "list":
		_ = json.NewEncoder(os.Stdout).Encode(list())
	case "version":
		fmt.Printf("sdterm-keeper %s\n", build)
	case "builds":
		dir, err := place.Dir()
		if err != nil {
			_ = json.NewEncoder(os.Stdout).Encode(hostkeeper.BuildsAnswer{Builds: []string{}, Error: err.Error()})
			os.Exit(1)
		}
		_ = json.NewEncoder(os.Stdout).Encode(hostkeeper.BuildsInUse(dir))
	case "page":
		dir, err := place.Dir()
		if err != nil {
			fmt.Fprintln(os.Stderr, "sdterm-keeper page:", err)
			os.Exit(1)
		}
		os.Exit(pages.Command(pages.Here(dir), os.Args[2:], os.Stdin, os.Stdout, os.Stderr))
	case "mcp":
		dir, err := place.Dir()
		if err != nil {
			fmt.Fprintln(os.Stderr, "sdterm-keeper mcp:", err)
			os.Exit(1)
		}
		if err := pages.MCP(pages.Here(dir), build, os.Stdin, os.Stdout); err != nil {
			fmt.Fprintln(os.Stderr, "sdterm-keeper mcp:", err)
			os.Exit(1)
		}
	case "pages-relay":
		if len(os.Args) != 3 {
			usage()
		}
		dir, err := place.Dir()
		if err == nil {
			err = pages.Relay(dir, os.Args[2], os.Stdin, os.Stdout)
		}
		if err != nil {
			fmt.Fprintln(os.Stderr, "sdterm-keeper pages-relay:", err)
			os.Exit(1)
		}
	default:
		usage()
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: sdterm-keeper start | attach <id> | list | version | builds | keep | page <command> | mcp")
	os.Exit(2)
}

// startTimeout is how long a new keeper has to say it is ready.
const startTimeout = 10 * time.Second

func start(in io.Reader) StartAnswer {
	var req StartRequest
	if err := json.NewDecoder(in).Decode(&req); err != nil {
		return StartAnswer{Error: "reading the request: " + err.Error()}
	}
	dir, err := place.Dir()
	if err != nil {
		return StartAnswer{Error: err.Error()}
	}
	self, err := os.Executable()
	if err != nil {
		return StartAnswer{Error: err.Error()}
	}
	id, err := keeper.NewID()
	if err != nil {
		return StartAnswer{Error: err.Error()}
	}
	extra := map[string]string{pages.KeeperVariable: id}
	for k, v := range req.Env {
		extra[k] = v
	}
	launch := termhost.Launch{Argv: req.Argv, Dir: req.Dir, Env: os.Environ(), TermProgram: req.TermProgram,
		Extra: extra}
	if req.ShellIntegration {
		launch.IntegrationDir = filepath.Join(filepath.Dir(self), "shell-integration")
	}
	prog, err := termhost.Prepare(launch)
	if err != nil {
		return StartAnswer{Error: err.Error()}
	}
	conn, err := keeper.Start([]string{self, "keep"}, keeper.Config{Socket: keeper.SocketPath(dir, id), KeeperID: id,
		Path: prog.Path, Argv: prog.Argv, Dir: prog.Dir, Env: prog.Env, Columns: req.Columns, Rows: req.Rows,
		Meta: req.Meta, Build: build}, startTimeout)
	if err != nil {
		return StartAnswer{Error: err.Error()}
	}
	conn.Close() // the client attaches with attach; the program runs on
	return StartAnswer{KeeperID: id}
}

// attach joins in and out to keeper id's socket until either side ends.
func attach(id string, in io.Reader, out io.Writer) error {
	if !keeper.ValidID(id) {
		return fmt.Errorf("%q is not a keeper id", id)
	}
	dir, err := place.Dir()
	if err != nil {
		return err
	}
	conn, err := net.Dial("unix", keeper.SocketPath(dir, id))
	if err != nil {
		return fmt.Errorf("keeper %s is not running: %w", id, err)
	}
	defer conn.Close()
	done := make(chan struct{}, 2)
	go func() {
		_, _ = io.Copy(conn, in)
		// The client is gone (its channel closed): the keeper sees the connection end, as a local
		// client's would, and keeps the program.
		conn.Close()
		done <- struct{}{}
	}()
	go func() {
		_, _ = io.Copy(out, conn)
		done <- struct{}{}
	}()
	<-done
	return nil
}

func list() ListAnswer {
	dir, err := place.Dir()
	if err != nil {
		return ListAnswer{Boot: hostboot.ID(), Keepers: []hostkeeper.Listed{}, Error: err.Error()}
	}
	return hostkeeper.ListFolder(dir)
}
