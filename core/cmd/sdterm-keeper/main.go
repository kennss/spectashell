// main.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: sdterm-keeper, the program that holds a shell (Docs/DESIGN.md §5.1, §5.3; the keeper
// itself is the engine's, engine/keeper). The Mac app carries it for its local shells; the core
// puts it on hosts that allow it.
//
// Usage:
//   sdterm-keeper keep       the keeper itself: a keeper.Config on standard input (keeper.Main)
//   sdterm-keeper version    prints "sdterm-keeper <build>", for the installer
//
// Notes:
// - build is set at link time (-ldflags "-X main.build=…") by scripts/build-keeper.sh.
// - start, attach and list, which reach keepers on a host over SSH, come with M3 (DESIGN.md §9).

package main

import (
	"fmt"
	"os"

	"github.com/kennss/sdTerm/engine/keeper"
)

var build = "dev"

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: sdterm-keeper keep | version")
		os.Exit(2)
	}
	switch os.Args[1] {
	case "keep":
		os.Exit(keeper.Main())
	case "version":
		fmt.Printf("sdterm-keeper %s\n", build)
	default:
		fmt.Fprintf(os.Stderr, "sdterm-keeper: unknown command %q\n", os.Args[1])
		os.Exit(2)
	}
}
