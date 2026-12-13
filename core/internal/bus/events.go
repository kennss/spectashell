// events.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: the engine's callbacks turned into the messages the app hears: a program's status,
// a finished command, and the triggers an app gives in TerminalOpen and changes with
// TerminalTriggers (Docs/design/01-DESIGN.md §4.2, 04-APP.md §3); and the arrangement an app gives a
// terminal for its keeper (SetArrangement, 05-WINDOWS.md §1).
//
// Notes:
// - Taken from SiliconDesk's host/internal/session/termstatus.go (statusMessage, the command
//   message) and host/internal/session/terminal.go (compileTriggers) on 2026-10-23.

package bus

import (
	"fmt"
	"regexp"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/keeper"
	"github.com/kennss/spectashell-keeper/term"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
)

func statusMessage(st term.Status, restored bool) *pb.TerminalStatus {
	m := &pb.TerminalStatus{State: st.State, Kind: st.Kind, App: st.App, Title: st.Title, Message: st.Message,
		Indeterminate: st.Indeterminate, Restored: restored}
	if st.Progress >= 0 {
		p := uint32(st.Progress)
		m.Progress = &p
	}
	return m
}

func commandMessage(c term.CommandFinished) *pb.TerminalCommandFinished {
	m := &pb.TerminalCommandFinished{Command: c.Command}
	if c.HasExitCode {
		code := int32(c.ExitCode)
		m.ExitCode = &code
	}
	if c.HasDuration {
		ms := uint64(c.Duration.Milliseconds())
		m.DurationMs = &ms
	}
	return m
}

// onTriggers replaces terminal t's triggers; for a terminal on a host, its next connection takes
// them too. A pattern RE2 cannot read is logged, and the terminal keeps the triggers it had.
func (c *Core) onTriggers(m *pb.TerminalTriggers) {
	triggers, err := compileTriggers(m.GetTriggers())
	if err != nil {
		c.log(cpb.Log_LEVEL_ERROR, err.Error())
		return
	}
	id := m.GetTerminalId()
	c.mu.Lock()
	t := c.terminals[id]
	if rm := c.remotes[id]; rm != nil {
		rm.triggers = triggers
	}
	c.mu.Unlock()
	if t != nil {
		t.host.SetTriggers(triggers)
	}
}

// onSetArrangement keeps a terminal's arrangement among others (05-WINDOWS.md §1) and tells its
// keeper now, when it is attached; attach tells it at every later attach.
func (c *Core) onSetArrangement(m *cpb.SetArrangement) {
	id := m.GetTerminalId()
	c.mu.Lock()
	c.arrangements[id] = m.GetArrangement()
	t := c.terminals[id]
	c.mu.Unlock()
	if t != nil {
		t.host.RememberArrangement(m.GetArrangement())
	}
}

// compileTriggers reads an app's triggers; an error names a pattern RE2 cannot read.
func compileTriggers(in []*pb.TerminalTrigger) ([]term.Trigger, error) {
	out := make([]term.Trigger, 0, len(in))
	for _, tr := range in {
		re, err := regexp.Compile(tr.GetPattern())
		if err != nil {
			return nil, fmt.Errorf("trigger %q: %v", tr.GetId(), err)
		}
		out = append(out, term.Trigger{ID: tr.GetId(), Pattern: re, Highlight: tr.GetHighlight(), Notify: tr.GetNotify()})
	}
	return out, nil
}

// infoMessage is what runs in a shell, as the app hears it.
func infoMessage(i keeper.Info) *pb.TerminalInfo {
	m := &pb.TerminalInfo{Program: i.Program, Directory: i.Directory, Branch: i.Branch, Remote: i.Remote,
		ProgramPid: uint32(max(i.ProgramPID, 0)), Resume: i.Resume}
	for _, p := range i.Ports {
		m.Ports = append(m.Ports, &pb.TerminalPort{Port: uint32(p.Port), Everywhere: p.Everywhere, Process: p.Process})
	}
	return m
}

// colorsOf turns the views' colours into the emulator's.
func colorsOf(c *pb.TerminalColors) term.Colors {
	out := term.DefaultColors(false)
	out.Foreground, out.Background, out.Cursor = c.GetForeground(), c.GetBackground(), c.GetCursor()
	for i, v := range c.GetPalette() {
		if i < len(out.Palette) {
			out.Palette[i] = v
		}
	}
	return out
}
