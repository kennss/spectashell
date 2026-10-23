// main.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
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
//
// Notes:
// - build is set at link time (-ldflags "-X main.build=…") by scripts/build-keeper.sh.
// - The keepers' folder is the engine's keeper.Place: /tmp/sdterm-<uid>/keepers on Linux,
//   ~/Library/Application Support/sdTerm/keepers on macOS, or SDTERM_RUNTIME_DIR; it must be the
//   user's own, or nothing starts (§5.3).
// - start prepares the program as the Mac app's core does for a local shell (termhost.Prepare):
//   the login shell with the terminal's variables, LANG from the request, and shell integration,
//   whose scripts it writes beside this binary (shell-integration/), from the binary itself.
// - boot is what changes when the host restarts (Linux's boot_id, the Mac's kern.boottime), so the
//   app can tell keepers that ended with a restart from keepers that were closed (§5.3).

package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"time"

	"github.com/kennss/sdTerm/core/internal/hostkeeper"
	"github.com/kennss/sdTerm/engine/keeper"
	"github.com/kennss/sdTerm/engine/paneinfo"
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
	default:
		usage()
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: sdterm-keeper start | attach <id> | list | version | keep")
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
	launch := termhost.Launch{Argv: req.Argv, Dir: req.Dir, Env: os.Environ(), TermProgram: req.TermProgram,
		Extra: req.Env}
	if req.ShellIntegration {
		launch.IntegrationDir = filepath.Join(filepath.Dir(self), "shell-integration")
	}
	prog, err := termhost.Prepare(launch)
	if err != nil {
		return StartAnswer{Error: err.Error()}
	}
	id, err := keeper.NewID()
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
	answer := ListAnswer{Boot: bootID(), Keepers: []hostkeeper.Listed{}}
	dir, err := place.Dir()
	if err != nil {
		answer.Error = err.Error()
		return answer
	}
	reader := paneinfo.NewReader()
	for _, d := range keeper.List(dir) {
		listed := hostkeeper.Listed{Description: d}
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
