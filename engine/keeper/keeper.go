// keeper.go
// Author: Kennt Kim
// Created: 2026-10-14 · Last updated: 2026-10-23
//
// Purpose: the keeper process (`sdterm-keeper keep`, Docs/KEEPER.md): it holds one terminal
// program on its pseudo-terminal, keeps the program's recent output, and serves one client at a
// time over a Unix socket, so the program outlives the client that started it.
//
// Notes:
// - Taken from SiliconDesk's host/internal/keeper/keeper.go on 2026-10-23. Grown in sdTerm: the
//   description beside the socket (describe), TakenOver before a connection is closed for another,
//   and refreshing the times of the socket, the description and their folders (refreshTimes),
//   which SiliconDesk's session did and here no session does (Docs/DESIGN.md §5.3); and what runs in
//   the shell (watchInfo, the engine's paneinfo), read here beside the shell — on whichever machine
//   it is — every infoEvery while a client is connected, and sent as Info when it changed and to
//   every client that connects.
// - Where these notes say "session", read the client: whoever is connected.
// - Start-up: the session writes a Config (JSON) to the keeper's standard input and closes it; the
//   keeper starts the program, listens on Config.Socket and prints "ready" (or "error: <reason>")
//   on its standard output, then points its standard streams at /dev/null.
// - A new connection takes over from the previous one (a new session replaces an old one). Each
//   connection gets Hello, the kept output, ReplayEnd, the Exit if the program ended, then live
//   output. Output written while no session is connected is only kept.
// - The keeper ends after Hangup (the app closed the terminal: the program's process group gets
//   SIGHUP, as a terminal closing does), after Stop (SIGTERM, then SIGKILL after stopGrace, to the
//   program's whole process group until it is empty, the program gone or not: a web app's server
//   shuts down its work on SIGTERM, and its children must not outlive it), or after exitedIdle
//   with the program ended and no session connected. A session that merely disconnects — it ended, or it only looked (Discover) — never
//   ends it: the next session may still adopt the terminal and show its exit.
// - The kept output is the last keptBytes bytes, starting at a clean place (CleanStart): cut
//   anywhere, it could begin inside an escape sequence, whose tail the next session's emulator
//   would print as text. That emulator rebuilds the screen (and some history) from it.
// - Modes the program set before the replayed output (bracketed paste, mouse reports, the kitty
//   keyboard flags, the alternate screen, the title) would be lost with the output that set them:
//   the output cut off is fed to an emulator of the keeper's own (modes), and a replay starts with
//   its ModeSequences. The replay starts exactly where that emulator stopped reading. It follows
//   the shell's running command too (shell integration), so a long command's end is still known.
// - The kept output remembers the terminal's size it was written at (sizes, Size frames,
//   2026-10-23): a program writes for the width it was told, and output replayed at another width
//   comes out wrong — zsh's end-of-line mark (PROMPT_SP: "%" and a width of spaces) written at 80
//   columns and replayed at 69 wraps and leaves a "%" above every prompt. A replay sends each
//   stretch of output after the size it was written at, so a client draws it as a client connected
//   all along did; the modes emulator reads it at those sizes too.

//go:build unix

package keeper

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"sync"
	"syscall"
	"time"

	"github.com/creack/pty"
	"golang.org/x/sys/unix"

	"github.com/kennss/sdTerm/engine/paneinfo"
	"github.com/kennss/sdTerm/engine/term"
)

const (
	keptBytes  = 1 << 20
	exitedIdle = 24 * time.Hour
	// refreshEvery is how often the keeper touches its socket, description and folders, well
	// inside systemd-tmpfiles' shortest common age for /tmp (10 days on Ubuntu, 1 day on some).
	refreshEvery = time.Hour
	// infoEvery is how often what runs in the shell is read while a client is connected.
	infoEvery = 2 * time.Second
	// stopGrace is how long a program has to end after SIGTERM before it gets SIGKILL (Stop).
	stopGrace = 10 * time.Second
)

// Config is what a session hands a new keeper.
type Config struct {
	Socket   string   `json:"socket"`
	KeeperID string   `json:"keeper_id"`
	Path     string   `json:"path"`
	Argv     []string `json:"argv"`
	Dir      string   `json:"dir"`
	Env      []string `json:"env"`
	Columns  int      `json:"columns"`
	Rows     int      `json:"rows"`
	Meta     Meta     `json:"meta"`
	// Build names the keeper program, for its description (Description.Build).
	Build string `json:"build,omitempty"`
}

type keeper struct {
	cfg      Config
	started  time.Time
	ptmx     *os.File
	cmd      *exec.Cmd
	listener net.Listener

	// out guards what sessions see in order: the kept output, the current connection and the exit.
	out        sync.Mutex
	kept       []byte
	modes      *term.Terminal // has read kept[:fed] and everything cut off before it
	fed        int
	sizes      []sizeMark // the size in effect from each offset of kept on; the first is at 0
	conn       net.Conn
	exit       *Exit
	cols, rows int
	meta       Meta
	idle       *time.Timer
	lastInfo   *Info         // what the connected client was last sent
	infoNow    chan struct{} // asks watchInfo to read at once (a client connected)
}

// Main runs a keeper process and returns its exit status.
func Main() int {
	var cfg Config
	if err := json.NewDecoder(os.Stdin).Decode(&cfg); err != nil {
		fmt.Println("error: bad configuration:", err)
		return 2
	}
	k, err := start(cfg)
	if err != nil {
		fmt.Println("error:", err)
		return 1
	}
	k.out.Lock()
	k.describe()
	k.out.Unlock()
	go k.refreshTimes()
	go k.watchInfo()
	fmt.Println("ready")
	detachStdio()
	k.serve()
	return 0
}

// detachStdio points the standard streams at /dev/null: the session's pipes must not stay open.
func detachStdio() {
	null, err := os.OpenFile(os.DevNull, os.O_RDWR, 0)
	if err != nil {
		return
	}
	for _, fd := range []int{0, 1, 2} {
		_ = unix.Dup2(int(null.Fd()), fd)
	}
	null.Close()
}

func start(cfg Config) (*keeper, error) {
	if cfg.Columns <= 0 || cfg.Rows <= 0 {
		cfg.Columns, cfg.Rows = 80, 24
	}
	_ = os.Remove(cfg.Socket)
	ln, err := net.Listen("unix", cfg.Socket)
	if err != nil {
		return nil, err
	}
	if err := os.Chmod(cfg.Socket, 0o600); err != nil {
		ln.Close()
		return nil, err
	}
	cmd := &exec.Cmd{Path: cfg.Path, Args: cfg.Argv, Dir: cfg.Dir, Env: cfg.Env}
	ptmx, err := pty.StartWithSize(cmd, &pty.Winsize{Cols: uint16(cfg.Columns), Rows: uint16(cfg.Rows)})
	if err != nil {
		ln.Close()
		os.Remove(cfg.Socket)
		return nil, fmt.Errorf("start %s: %w", cfg.Path, err)
	}
	return &keeper{cfg: cfg, started: time.Now(), ptmx: ptmx, cmd: cmd, listener: ln,
		cols: cfg.Columns, rows: cfg.Rows, meta: cfg.Meta, modes: newModes(cfg.Columns, cfg.Rows),
		sizes:   []sizeMark{{cols: cfg.Columns, rows: cfg.Rows}},
		infoNow: make(chan struct{}, 1)}, nil
}

func (k *keeper) serve() {
	readDone := make(chan struct{})
	go k.readProgram(readDone)
	go k.waitProgram(readDone)
	for {
		conn, err := k.listener.Accept()
		if err != nil {
			return // closed by finish
		}
		go k.session(conn)
	}
}

// readProgram keeps the program's output and passes it to the connected session.
func (k *keeper) readProgram(done chan<- struct{}) {
	defer close(done)
	buf := make([]byte, 64*1024)
	for {
		n, err := k.ptmx.Read(buf)
		if n > 0 {
			k.out.Lock()
			k.keep(buf[:n])
			if k.conn != nil && writeBytes(k.conn, frameOutput, buf[:n]) != nil {
				k.dropConn(k.conn)
			}
			k.out.Unlock()
		}
		if err != nil {
			return // EIO once every holder of the terminal has closed it, or the master was closed
		}
	}
}

// newModes makes the emulator that follows the modes of output cut off: no history, and the
// terminal's size, so a command line typed on the screen reads as it was typed (shell
// integration's running command, which ModeSequences carries too). It has no clock: the output it
// reads was written earlier, so a command's start is known only when the shell gave it.
func newModes(cols, rows int) *term.Terminal {
	host, _ := os.Hostname()
	return term.New(term.Options{Columns: cols, Rows: rows, HistoryLimit: -1, Hostname: host})
}

func (k *keeper) keep(b []byte) {
	k.kept = append(k.kept, b...)
	if len(k.kept) > 2*keptBytes {
		cut := len(k.kept) - keptBytes
		k.feedModes(cut)
		k.kept = append([]byte(nil), k.kept[cut:]...)
		k.fed -= cut
		k.sizes = sizesFrom(k.sizes, cut)
	}
}

// sizeMark says that the kept output from offset at on was written with the terminal cols × rows.
type sizeMark struct{ at, cols, rows int }

// markSize records that the output kept from now on is written at cols × rows; out is held.
func (k *keeper) markSize(cols, rows int) {
	last := &k.sizes[len(k.sizes)-1]
	switch {
	case last.cols == cols && last.rows == rows:
	case last.at < len(k.kept):
		k.sizes = append(k.sizes, sizeMark{at: len(k.kept), cols: cols, rows: rows})
	case len(k.sizes) > 1 && k.sizes[len(k.sizes)-2].cols == cols && k.sizes[len(k.sizes)-2].rows == rows:
		// Back to the size before, with no output written at the one between: that one goes.
		k.sizes = k.sizes[:len(k.sizes)-1]
	default:
		last.cols, last.rows = cols, rows // no output was written at the previous size
	}
}

// sizesFrom is marks for kept output whose first cut bytes were dropped: the size in effect at
// cut becomes the first mark, at 0.
func sizesFrom(marks []sizeMark, cut int) []sizeMark {
	i := 0
	for i+1 < len(marks) && marks[i+1].at <= cut {
		i++
	}
	out := append([]sizeMark(nil), marks[i:]...)
	for j := range out {
		out[j].at = max(out[j].at-cut, 0)
	}
	return out
}

// sizeAt is the mark in effect at offset off of kept, and the offset where the next one starts
// (past the end of kept when none does).
func (k *keeper) sizeAt(off int) (sizeMark, int) {
	i := 0
	for i+1 < len(k.sizes) && k.sizes[i+1].at <= off {
		i++
	}
	if i+1 < len(k.sizes) {
		return k.sizes[i], k.sizes[i+1].at
	}
	return k.sizes[i], len(k.kept) + 1
}

// feedModes has the modes emulator read the kept output up to offset end, each stretch at the
// size it was written at.
func (k *keeper) feedModes(end int) {
	for k.fed < end {
		size, next := k.sizeAt(k.fed)
		stop := min(end, next)
		k.modes.Resize(size.cols, size.rows)
		k.modes.Write(k.kept[k.fed:stop])
		k.fed = stop
	}
}

// replayPart is a stretch of a replay and the terminal's size it was written at.
type replayPart struct {
	cols, rows int
	out        []byte
}

// keptOutput is what a new session is replayed: the modes set before it, then the last keptBytes
// of output from a clean place (or from where an earlier replay started, if that is later), in
// stretches of one size each. The last part has the terminal's size now, with no output if nothing
// was written since it changed.
func (k *keeper) keptOutput() []replayPart {
	start := 0
	if len(k.kept) > keptBytes {
		start = len(k.kept) - len(CleanStart(k.kept[len(k.kept)-keptBytes:]))
	}
	start = max(start, k.fed)
	k.feedModes(start)
	var parts []replayPart
	for off := start; ; {
		size, next := k.sizeAt(off)
		end := min(next, len(k.kept))
		parts = append(parts, replayPart{cols: size.cols, rows: size.rows, out: k.kept[off:end]})
		if next > len(k.kept) {
			break // the size now
		}
		off = end
	}
	parts[0].out = append(k.modes.ModeSequences(), parts[0].out...)
	return parts
}

// KeptBytes is how much output a keeper keeps (and so replays at most): a replay this long was cut.
const KeptBytes = keptBytes

// cleanSearch is how far CleanStart looks for a clean place.
const cleanSearch = 64 << 10

// CleanStart drops the start of output that was cut at an arbitrary byte, up to the first escape
// or newline — a place where a terminal parser is in its ground state — so that no tail of an
// escape sequence or of a UTF-8 character is shown as text. Without one in the first 64 KiB it
// only drops UTF-8 continuation bytes.
func CleanStart(b []byte) []byte {
	limit := min(len(b), cleanSearch)
	for i := 0; i < limit; i++ {
		if b[i] == 0x1b {
			return b[i:]
		}
		if b[i] == '\n' {
			return b[i+1:]
		}
	}
	i := 0
	for i < len(b) && b[i]&0xc0 == 0x80 {
		i++
	}
	return b[i:]
}

// waitProgram records the exit once the program ended and its output was read (or briefly after:
// a background process may hold the terminal open).
func (k *keeper) waitProgram(readDone <-chan struct{}) {
	exit := exitOf(k.cmd.Wait())
	select {
	case <-readDone:
	case <-time.After(200 * time.Millisecond):
	}
	k.out.Lock()
	defer k.out.Unlock()
	k.exit = &exit
	k.describe()
	if k.conn != nil {
		if writeJSON(k.conn, frameExit, exit) != nil {
			k.dropConn(k.conn)
		}
	} else {
		k.idle = time.AfterFunc(exitedIdle, k.finish)
	}
}

func exitOf(err error) Exit {
	if err == nil {
		return Exit{}
	}
	var exit *exec.ExitError
	if errors.As(err, &exit) {
		if ws, ok := exit.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
			return Exit{Code: -1, Signal: unix.SignalName(ws.Signal())}
		}
		return Exit{Code: exit.ExitCode()}
	}
	return Exit{Code: -1}
}

// session serves one connection until it closes or another takes over.
func (k *keeper) session(conn net.Conn) {
	k.out.Lock()
	if k.conn != nil {
		// Taken over: the first client is told, so it knows its program still runs. A client that
		// stopped reading must not hold the keeper up.
		_ = k.conn.SetWriteDeadline(time.Now().Add(time.Second))
		_ = writeFrame(k.conn, frameTakenOver, nil)
		k.conn.Close()
		k.conn = nil
	}
	if k.idle != nil {
		k.idle.Stop()
		k.idle = nil
	}
	hello := Hello{Version: Version, KeeperID: k.cfg.KeeperID, PID: k.cmd.Process.Pid, Columns: k.cols, Rows: k.rows,
		Started: k.started.Unix(), Meta: k.meta, Exited: k.exit != nil}
	w := bufio.NewWriterSize(conn, 256*1024)
	err := writeJSON(w, frameHello, hello)
	for _, part := range k.keptOutput() {
		if err == nil {
			err = writeFrame(w, frameSize, sizePayload(part.cols, part.rows))
		}
		if err == nil {
			err = writeBytes(w, frameOutput, part.out)
		}
	}
	if err == nil {
		err = writeFrame(w, frameReplayEnd, nil)
	}
	if err == nil && k.exit != nil {
		err = writeJSON(w, frameExit, *k.exit)
	}
	if err == nil {
		err = w.Flush()
	}
	if err != nil {
		k.out.Unlock()
		conn.Close()
		return
	}
	k.conn = conn
	k.lastInfo = nil // the new client has heard nothing yet
	k.describe()     // attached now
	k.out.Unlock()
	select {
	case k.infoNow <- struct{}{}:
	default:
	}

	r := bufio.NewReader(conn)
	for {
		kind, payload, err := readFrame(r)
		if err != nil {
			k.out.Lock()
			k.dropConn(conn)
			k.out.Unlock()
			return
		}
		switch kind {
		case frameInput:
			_, _ = k.ptmx.Write(payload)
		case frameResize:
			if cols, rows, ok := sizeOf(payload); ok {
				// Under out, so the output read after the program was told is kept at the new size.
				k.out.Lock()
				_ = pty.Setsize(k.ptmx, &pty.Winsize{Cols: uint16(cols), Rows: uint16(rows)})
				k.cols, k.rows = cols, rows
				k.markSize(cols, rows)
				k.out.Unlock()
			}
		case frameMeta:
			var m Meta
			if json.Unmarshal(payload, &m) == nil {
				k.out.Lock()
				k.meta = m
				k.describe()
				k.out.Unlock()
			}
		case frameHangup:
			k.finish()
			return
		case frameStop:
			go k.stop()
		}
	}
}

// dropConn forgets conn if it is the current one; out is held.
func (k *keeper) dropConn(conn net.Conn) {
	conn.Close()
	if k.conn != conn {
		return
	}
	k.conn = nil
	k.describe() // no longer attached
	if k.exit != nil && k.idle == nil {
		k.idle = time.AfterFunc(exitedIdle, k.finish)
	}
}

// stop ends the program and whatever is left in its process group — gently (SIGTERM, then
// SIGKILL after stopGrace) — and then the keeper. The group, not the program, is waited for: a
// server's children outlive it when it dies first (MLflow's uvicorn workers kept serving after its
// main process was killed, 2026-10-19). The program's Exit reaches the connected session before the
// keeper ends.
func (k *keeper) stop() {
	if p := k.cmd.Process; p != nil {
		if !signalGroupUntilGone(p.Pid, syscall.SIGTERM, stopGrace) {
			signalGroupUntilGone(p.Pid, syscall.SIGKILL, 2*time.Second)
		}
	}
	for deadline := time.Now().Add(2 * time.Second); time.Now().Before(deadline); time.Sleep(20 * time.Millisecond) {
		k.out.Lock()
		reported := k.exit != nil
		k.out.Unlock()
		if reported {
			break
		}
	}
	k.finish()
}

// signalGroupUntilGone sends sig to process group pgid and reports whether the group was empty
// within wait (at once when it already was).
func signalGroupUntilGone(pgid int, sig syscall.Signal, wait time.Duration) bool {
	gone := func() bool { return errors.Is(syscall.Kill(-pgid, 0), syscall.ESRCH) }
	if gone() {
		return true
	}
	_ = syscall.Kill(-pgid, sig)
	for deadline := time.Now().Add(wait); time.Now().Before(deadline); time.Sleep(50 * time.Millisecond) {
		if gone() {
			return true
		}
	}
	return gone()
}

// finish hangs up the program and ends the keeper.
func (k *keeper) finish() {
	k.out.Lock()
	running := k.exit == nil
	k.out.Unlock()
	if p := k.cmd.Process; p != nil && running {
		_ = syscall.Kill(-p.Pid, syscall.SIGHUP)
	}
	k.listener.Close()
	_ = os.Remove(k.cfg.Socket)
	_ = os.Remove(DescriptionPath(k.cfg.Socket))
	_ = k.ptmx.Close()
	os.Exit(0)
}

// describe writes the keeper's description beside its socket (Description); out is held. It is
// written to a temporary name and renamed, so a reader never sees half of one.
func (k *keeper) describe() {
	d := Description{Version: Version, KeeperID: k.cfg.KeeperID, KeeperPID: os.Getpid(), PID: k.cmd.Process.Pid,
		Started: k.started.Unix(), Meta: k.meta, Exited: k.exit != nil, Build: k.cfg.Build, Attached: k.conn != nil,
		Exit: k.exit}
	b, err := json.Marshal(d)
	if err != nil {
		return
	}
	path := DescriptionPath(k.cfg.Socket)
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return
	}
	if err := os.Rename(tmp, path); err != nil {
		_ = os.Remove(tmp)
	}
}

// watchInfo reads what runs in the shell while a client is connected, and sends it when it changed,
// until the program ends.
func (k *keeper) watchInfo() {
	reader := paneinfo.NewReader()
	timer := time.NewTimer(infoEvery)
	for {
		select {
		case <-timer.C:
		case <-k.infoNow:
			timer.Stop()
		}
		timer.Reset(infoEvery)
		k.out.Lock()
		connected, directory, ended := k.conn != nil, k.meta.Directory, k.exit != nil
		k.out.Unlock()
		if ended {
			return
		}
		if !connected {
			continue
		}
		read, err := reader.Read(k.cmd.Process.Pid, directory)
		if err != nil {
			continue
		}
		info := infoOf(read)
		k.out.Lock()
		if k.conn != nil && (k.lastInfo == nil || !reflect.DeepEqual(*k.lastInfo, info)) {
			if writeJSON(k.conn, frameInfo, info) != nil {
				k.dropConn(k.conn)
			} else {
				k.lastInfo = &info
			}
		}
		k.out.Unlock()
	}
}

// infoOf is paneinfo's reading as the protocol carries it.
func infoOf(read paneinfo.Info) Info {
	info := Info{Program: read.Program, ProgramPID: read.ProgramPID, Directory: read.Directory, Branch: read.Branch,
		Remote: read.Remote, Resume: read.Resume}
	for _, p := range read.Ports {
		info.Ports = append(info.Ports, InfoPort{Port: p.Port, Everywhere: p.Everywhere, Process: p.Process})
	}
	return info
}

// refreshTimes touches the socket, the description and the two folders above them every
// refreshEvery, so that age-based cleaning of /tmp (systemd-tmpfiles) never takes them while the
// keeper runs.
func (k *keeper) refreshTimes() {
	dir := filepath.Dir(k.cfg.Socket)
	for {
		now := time.Now()
		for _, p := range []string{k.cfg.Socket, DescriptionPath(k.cfg.Socket), dir, filepath.Dir(dir)} {
			_ = os.Chtimes(p, now, now)
		}
		time.Sleep(refreshEvery)
	}
}
