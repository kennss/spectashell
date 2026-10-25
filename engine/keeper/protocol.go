// protocol.go
// Author: Kennt Kim
// Created: 2026-10-14 · Last updated: 2026-10-25
//
// Purpose: the keeper protocol (Docs/KEEPER.md) — how a client talks to the keeper process that
// holds a terminal program. It is version 1 forever: any later build must be able to talk to a
// keeper an earlier build started, so this file only ever grows.
//
// Notes:
// - Taken from SiliconDesk's host/internal/keeper/protocol.go on 2026-10-23; the wire format is
//   SiliconDesk's, unchanged, so the two speak the same protocol. Grown in sdTerm (2026-10-23):
//   TakenOver (keeper -> client), and the description each keeper writes beside its socket
//   (Description). Where these notes say "session", read the client.
// - A frame is a 4-byte big-endian length (of what follows), a 1-byte type and the payload.
// - Keeper -> session: Hello (JSON), Output (bytes) — first the kept output, then ReplayEnd, then
//   live output — and Exit (JSON) once the program ended; TakenOver (empty) just before the keeper
//   closes a connection because another client connected, so the first knows its program still
//   runs. A client from before TakenOver skips it and sees the connection end. Info (JSON, sdTerm,
//   2026-10-23): what runs in the shell (paneinfo), after the replay and whenever it changes.
//   Size (2 + 2 bytes, columns and rows, sdTerm, 2026-10-23): in the replay, before each stretch
//   of kept output, the terminal's size it was written at; the last one is the size now. A client
//   from before Size skips it and draws the whole replay at one size, as it always did.
// - Session -> keeper: Input (bytes), Resize (2 + 2 bytes, columns and rows), Meta (JSON, what the
//   keeper remembers for the next session: owner, persist, title, directory, restoration id, and
//   for a web app's server its port and token), Hangup, and Stop (added 2026-10-19 for web apps'
//   servers: SIGTERM, SIGKILL after stopGrace, then the keeper ends).
// - A keeper may hold a terminal program or a web app's server (Docs/apps/webapps.md §2.4): one
//   with Meta.Server set is a server, which no terminal adopts.
// - Unknown frame types are skipped and unknown JSON keys ignored, so either side may add types
//   or keys later; nothing existing may change meaning.
// - Frames are at most maxFrame bytes; Output and Input are split to stay below it.

package keeper

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
)

// Version is the protocol version keepers announce. It never changes (see the file notes).
const Version = 1

const maxFrame = 1 << 20

// Frame types.
const (
	frameHello     = 1
	frameOutput    = 2
	frameReplayEnd = 3
	frameExit      = 4
	frameTakenOver = 5
	frameInfo      = 6
	frameSize      = 7

	frameInput  = 10
	frameResize = 11
	frameMeta   = 12
	frameHangup = 13
	frameStop   = 14
)

// Hello is what a keeper says first on every connection.
type Hello struct {
	Version  int    `json:"version"`
	KeeperID string `json:"keeper_id"`
	PID      int    `json:"pid"`
	Columns  int    `json:"columns"`
	Rows     int    `json:"rows"`
	Started  int64  `json:"started"` // Unix seconds
	Meta     Meta   `json:"meta"`
	// Set when the program has ended (its Exit follows the replay too).
	Exited bool `json:"exited"`
}

// Meta is what a keeper keeps for the next session.
type Meta struct {
	// The app that owns the terminal, and whether it outlives a session.
	Owner   string `json:"owner"`
	Persist bool   `json:"persist"`
	// The last title and working directory the session saw (the keeper does not parse output).
	Title     string `json:"title"`
	Directory string `json:"directory"`
	// The app's name for the terminal's window (TerminalOpen.restoration_id); added after v1
	// shipped, so keepers started by earlier builds have none.
	RestorationID string `json:"restoration_id,omitempty"`
	// Set when the keeper holds a web app's server rather than a terminal program (added
	// 2026-10-19): what the next session needs to reach it.
	Server *Server `json:"server,omitempty"`
	// Client names the device that attached last ("Kennt's MacBook Pro"), as it told the keeper
	// (sdTerm, added 2026-10-23); Description.Attached says whether it still is.
	Client string `json:"client,omitempty"`
	// ClientID tells that device apart from others of the same name (sdTerm, added 2026-10-25):
	// two iPads both say "iPad", since iPadOS gives an app no other name for its device, and each
	// took a shell the other held for its own.
	ClientID string `json:"client_id,omitempty"`
}

// Server is what a keeper remembers of the web app's server it holds.
type Server struct {
	// The port it listens on, on the host's loopback.
	Port int `json:"port"`
	// The token its pages are opened with (Docs/apps/webapps.md §2.4).
	Token string `json:"token"`
}

// ErrTakenOver is what a connection's ReadEvents returns when another client took the keeper over.
var ErrTakenOver = errors.New("keeper: taken over by another client")

// Description is what a keeper writes beside its socket (<id>.json, mode 0600) when it starts,
// when its Meta changes, when its program ends and, at most every previewEvery, when its screen's
// last lines change, and removes when it ends: what a client lists
// without connecting, since connecting takes a keeper over (Docs/KEEPER.md).
type Description struct {
	Version  int    `json:"version"`
	KeeperID string `json:"keeper_id"`
	// KeeperPID is the keeper's own process: a description whose keeper is gone is stale.
	KeeperPID int `json:"keeper_pid"`
	// PID is the program's.
	PID     int   `json:"pid"`
	Started int64 `json:"started"` // Unix seconds
	Meta    Meta  `json:"meta"`
	Exited  bool  `json:"exited"`
	// Build names the keeper program that started it (Config.Build); empty when not given.
	Build string `json:"build,omitempty"`
	// Attached says a client is connected now — Meta.Client, once it told its name — and Exit how
	// the program ended, once it has (added 2026-10-23; absent from earlier keepers).
	Attached bool  `json:"attached,omitempty"`
	Exit     *Exit `json:"exit,omitempty"`
	// Preview is the last lines of the terminal's screen, at most previewLines, its blank ones at
	// the bottom left out and each line's trailing spaces, as the keeper's own emulator draws the
	// output (sdTerm, added 2026-10-25; absent from earlier keepers): what a device that has not
	// opened the shell shows of it.
	Preview []string `json:"preview,omitempty"`
	// FullScreen says the program draws its whole screen (the alternate screen: an editor, top, an
	// agent's interface), so Preview is a piece of that interface rather than output; ScreenTitle
	// is the title the program set (OSC 0 or 2: Claude Code's names its task). Both sdTerm's,
	// added 2026-10-25; absent from earlier keepers.
	FullScreen  bool   `json:"full_screen,omitempty"`
	ScreenTitle string `json:"screen_title,omitempty"`
}

// Info is what runs in the shell, as the keeper reads it beside it (Docs/DESIGN.md §5.3; the
// engine's paneinfo).
type Info struct {
	Program    string     `json:"program"`
	ProgramPID int        `json:"program_pid"`
	Directory  string     `json:"directory"`
	Branch     string     `json:"branch,omitempty"`
	Ports      []InfoPort `json:"ports,omitempty"`
	Remote     string     `json:"remote,omitempty"`
	Resume     string     `json:"resume,omitempty"`
}

// InfoPort is a TCP port the shell's processes listen on.
type InfoPort struct {
	Port       uint16 `json:"port"`
	Everywhere bool   `json:"everywhere,omitempty"`
	Process    string `json:"process,omitempty"`
}

// Exit is how the program ended.
type Exit struct {
	Code   int    `json:"code"`
	Signal string `json:"signal"`
}

func writeFrame(w io.Writer, kind byte, payload []byte) error {
	if len(payload)+1 > maxFrame {
		return fmt.Errorf("keeper: frame of %d bytes is too large", len(payload))
	}
	head := make([]byte, 5)
	binary.BigEndian.PutUint32(head, uint32(len(payload)+1))
	head[4] = kind
	if _, err := w.Write(append(head, payload...)); err != nil {
		return err
	}
	return nil
}

func writeJSON(w io.Writer, kind byte, v any) error {
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return writeFrame(w, kind, b)
}

// writeBytes sends data as frames of at most maxFrame-1 bytes.
func writeBytes(w io.Writer, kind byte, data []byte) error {
	for len(data) > 0 {
		n := min(len(data), maxFrame-1)
		if err := writeFrame(w, kind, data[:n]); err != nil {
			return err
		}
		data = data[n:]
	}
	return nil
}

func readFrame(r io.Reader) (byte, []byte, error) {
	head := make([]byte, 5)
	if _, err := io.ReadFull(r, head); err != nil {
		return 0, nil, err
	}
	n := binary.BigEndian.Uint32(head)
	if n == 0 || n > maxFrame {
		return 0, nil, errors.New("keeper: bad frame length")
	}
	payload := make([]byte, n-1)
	if _, err := io.ReadFull(r, payload); err != nil {
		return 0, nil, err
	}
	return head[4], payload, nil
}

// sizePayload is a Resize's or a Size's payload.
func sizePayload(cols, rows int) []byte {
	b := make([]byte, 4)
	binary.BigEndian.PutUint16(b, uint16(cols))
	binary.BigEndian.PutUint16(b[2:], uint16(rows))
	return b
}

// sizeOf reads a Resize's or a Size's payload; ok is false for a malformed one or a zero size.
func sizeOf(b []byte) (cols, rows int, ok bool) {
	if len(b) != 4 {
		return 0, 0, false
	}
	cols, rows = int(binary.BigEndian.Uint16(b)), int(binary.BigEndian.Uint16(b[2:]))
	return cols, rows, cols > 0 && rows > 0
}
