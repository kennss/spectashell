// keepers.go
// Author: Kennt Kim
// Created: 2026-10-25 · Last updated: 2026-10-30
//
// Purpose: this Mac's own keepers among those in its keepers' folder (Docs/design/02-CONNECTIONS.md
// §1, 02-CONNECTIONS.md §3). A keeper a connection to this Mac started — another device's shell on
// it, or this Mac's reached over SSH as a host — lives in the same folder as the app's local shells
// (~/Library/Application Support/SpectaShell/keepers, the place KEEPER.md §5 gives both), and is
// not a local shell of this app: taken as one, it was restored into a local tab at launch, attached
// there, and taken from the device that held it (MacbookPro's two shells, 2026-10-25).
//
// Notes:
// - Such a keeper runs the keeper program the installer put in ~/.local/share/spectashell/<build>/
//   (install.Ensure); the app's own run the app's (Start.keeper_path), wherever the app is. So a
//   keeper is the app's unless its program is under that folder — which also holds for keepers
//   started before this was written, which carry no other mark.

//go:build unix

package bus

import (
	"os"

	"github.com/kennss/spectashell-keeper/host/hostkeeper"
	"github.com/kennss/spectashell-keeper/host/procs"
	"github.com/kennss/spectashell-keeper/keeper"
)

// startedOverSSH says whether keeper d was started by a connection to this machine: its program is
// the one the installer puts on hosts.
func startedOverSSH(d keeper.Description) bool {
	home, err := os.UserHomeDir()
	if err != nil {
		return false
	}
	return hostkeeper.BuildOf(home, procs.Executable(d.KeeperPID)) != ""
}

// ownKeepers is the app's own keepers in dir, without those connections to this Mac started.
func ownKeepers(dir string) []keeper.Description {
	var own []keeper.Description
	for _, d := range keeper.List(dir) {
		if !startedOverSSH(d) {
			own = append(own, d)
		}
	}
	return own
}

// ownListed is ListFolder's answer for dir without the keepers connections to this Mac started.
func ownListed(dir string) hostkeeper.ListAnswer {
	listed := hostkeeper.ListFolder(dir)
	own := listed.Keepers[:0]
	for _, k := range listed.Keepers {
		if !startedOverSSH(k.Description) {
			own = append(own, k)
		}
	}
	listed.Keepers = own
	return listed
}
