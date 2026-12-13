// ends.go
// Author: Kennt Kim
// Created: 2026-10-26 · Last updated: 2026-12-13
//
// Purpose: how a shell's keeper ended, for a device whose shell is gone (engine/Docs/KEEPER.md §7,
// Docs/design/02-CONNECTIONS.md §3): every hangup names this device to the keeper (who), and a
// keeper found gone is told to the app with the end it left (keeperEnd) and written in the
// connection's log (endSentence). Kennt, 2026-10-26: the Mac closed two shells, and the iPads' tabs
// said only that their programs had ended. And who started a keeper (startedBy): this device, kept
// by every keeper it starts, so another device closing the shell leaves it running.
//
// Notes:
// - The log line is the core's, in the device's local time; the pane's words are the app's.

//go:build unix

package bus

import (
	"fmt"
	"time"

	"github.com/kennss/spectashell-keeper/keeper"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
)

// who is this device as it names itself to keepers (termhost.Config.Client, ClientID).
func who(start *cpb.Start) keeper.Who {
	return keeper.Who{Client: start.GetDeviceName(), ClientID: start.GetDeviceId()}
}

// startedBy is this device as a keeper it starts keeps it (keeper.Meta.StartedBy); nil when the
// app named no device.
func startedBy(start *cpb.Start) *keeper.Who {
	if start.GetDeviceId() == "" {
		return nil
	}
	w := who(start)
	return &w
}

// startedByID is the id of the device that started the keeper meta describes; empty when it
// keeps none.
func startedByID(meta keeper.Meta) string {
	if meta.StartedBy == nil {
		return ""
	}
	return meta.StartedBy.ClientID
}

// keeperEnd is end as the app reads it; nil for nil.
func keeperEnd(end *keeper.End) *cpb.KeeperEnd {
	if end == nil {
		return nil
	}
	out := &cpb.KeeperEnd{Ended: end.Ended}
	switch end.How {
	case keeper.EndClosed:
		out.How = cpb.KeeperEnd_HOW_CLOSED
	case keeper.EndStopped:
		out.How = cpb.KeeperEnd_HOW_STOPPED
	case keeper.EndExpired:
		out.How = cpb.KeeperEnd_HOW_EXPIRED
	case keeper.EndLost:
		out.How = cpb.KeeperEnd_HOW_LOST
	case keeper.EndSignalled:
		out.How, out.KeeperSignal = cpb.KeeperEnd_HOW_SIGNALLED, end.Signal
	}
	if end.By != nil {
		out.By, out.ById = end.By.Client, end.By.ClientID
	}
	if end.Exit != nil {
		out.Exited, out.ExitCode, out.Signal = true, int32(end.Exit.Code), end.Exit.Signal
	}
	return out
}

// endSentence says how end came, for a connection's log: "closed by MacBook Pro at 00:22".
func endSentence(end *keeper.End) string {
	at := ""
	if end.Ended > 0 {
		at = " at " + time.Unix(end.Ended, 0).Format("2006-01-02 15:04")
	}
	exit := ""
	if end.Exit != nil {
		if end.Exit.Signal != "" {
			exit = "its program was ended by " + end.Exit.Signal + ", then "
		} else {
			exit = fmt.Sprintf("its program exited with code %d, then ", end.Exit.Code)
		}
	}
	switch end.How {
	case keeper.EndClosed:
		if end.By != nil && end.By.Client != "" {
			return exit + "it was closed by " + end.By.Client + at
		}
		return exit + "it was closed by a device that did not say which" + at
	case keeper.EndStopped:
		return exit + "it was stopped" + at
	case keeper.EndExpired:
		return exit + "no device opened it for a day; it ended" + at
	case keeper.EndLost:
		return exit + "its keeper stopped without a word (killed, or the machine went down); found" + at
	case keeper.EndSignalled:
		return exit + "its keeper was ended by " + end.Signal + at
	}
	if exit != "" {
		return exit[:len(exit)-len(", then ")] + at // its keeper still holds the ended program
	}
	return "it ended" + at
}
