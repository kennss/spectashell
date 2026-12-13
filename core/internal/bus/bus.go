// bus.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: SDCore's message layer (Docs/design/01-DESIGN.md §4.2): it reads the app's messages
// (AppToCore), runs the terminals they ask for on the engine, and sends back their frames and
// events (CoreToApp) through one function, out.
//
// Notes:
// - Threading: Send copies a message and queues it; one goroutine applies them in order, so a
//   terminal's input keeps its order. Opening a terminal can wait for a keeper to start, so each
//   open runs on a goroutine of its own and the queue goes on; messages for a terminal still
//   opening are held and applied, in order, once it is attached (an app may type into a terminal
//   the moment it asks for it), and dropped if the open fails.
// - out is called from many goroutines — the dispatcher, each terminal's reader, the pacers'
//   timers — one at a time (outMu), and must not block: the app copies the bytes and hands them to
//   its main actor.
// - A terminal's frames go through its Pacer (engine/termhost/pacer.go); the app acknowledges
//   each with TerminalAck once applied.
// - The title and folder a program reports are sent as events when they change, and told to its
//   keeper, which describes the terminal with them to whoever lists it later.
// - Bells are one event per piece of output, however many it held (SiliconDesk's PROTOCOL.md
//   §7.2): a bell sets a flag that the next change turns into one event.
// - Terminals on hosts, and the questions their connections ask, are hosts.go's; files on hosts
//   are files.go's; agents' commands to the pages beside their shells are pages.go's.
// - A crash in Go code is written to Start.crash_file by the runtime (debug.SetCrashOutput), and
//   the next start hands it to the app (01-DESIGN.md §4.4).
// - A local shell's keeper, and a console in it, run the copy of the app's keeper program in
//   Start.keeper_programs (keeperprogram), never the app's own: an update deletes the old app,
//   and a keeper whose program is gone loses its shells' protected folders
//   (02-CONNECTIONS.md §1). Older builds' copies go at each start once nothing runs them.

//go:build unix

package bus

import (
	"context"
	"errors"
	"fmt"
	"os"
	"regexp"
	"runtime/debug"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"google.golang.org/protobuf/proto"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/host/hostkeeper"
	"github.com/kennss/spectashell-keeper/host/pages"
	"github.com/kennss/spectashell-keeper/keeper"
	"github.com/kennss/spectashell-keeper/term"
	"github.com/kennss/spectashell-keeper/termhost"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/keeperprogram"
	"github.com/kennss/spectashell/core/internal/sshc"
)

const (
	// keeperStartup is how long a new keeper has to say it is ready.
	keeperStartup = 10 * time.Second
	// queueLength bounds the messages waiting for the dispatcher; Send blocks beyond it.
	queueLength = 1024
)

// Core is one running SDCore.
type Core struct {
	outMu  sync.Mutex
	out    func([]byte)
	closed bool // under outMu: Stop was called, out is never called again

	queue chan []byte
	tasks chan func()
	done  chan struct{}
	stop  sync.Once
	// ctx ends with the core: connections being made stop.
	ctx    context.Context
	cancel context.CancelFunc

	mu         sync.Mutex
	start      *cpb.Start
	keepersDir string
	localErr   string
	// The copies of the keeper program local shells run (Start.keeper_programs); nil: they run
	// Start.keeper_path as it is.
	programs  *keeperprogram.Programs
	colors    term.Colors
	hasColors bool
	terminals map[uint64]*terminal
	opening   map[uint64][]*cpb.AppToCore
	usedIDs   map[uint64]bool
	// The size each terminal's pane last asked for (its open, then each Resize). A keeper keeps
	// its last client's size, so a link attached again — after a lost connection, or taken back
	// from another device — is given this one: the pane reports its size once, and an iPhone's
	// pane drew an iPad's 131 x 41 (2026-10-24).
	sizes map[uint64][2]int
	// The arrangement each terminal's app last gave (SetArrangement), told to its keeper again at
	// each attach: a terminal taken back from another device is given this device's desk again.
	arrangements map[uint64]string
	// The app's environment: Start.environment when it gives one, else the process's as Go took it.
	// Set once, by Start, before anything reads it.
	environment []string
	// Whether the device is in front (SetFront, push.go; a reconnect waiting for it, untilFront), and
	// what stops renewing its lease.
	front     bool
	frontStop chan struct{}

	// Connections to hosts (hosts.go).
	pool         sshc.Pool
	hostKeys     *sshc.KnownHosts
	keysMu       sync.Mutex // orders the TrustedHostKeys sent (sendTrustedKeys)
	connecting   map[uint64]*connecting
	questions    map[uint64]chan *cpb.Answer
	nextQuestion uint64
	// Terminals on hosts, by id, while open; and each connection's keeper (installed, the boot).
	remotes     map[uint64]*remote
	hostKeepers map[*sshc.Client]*hostKeeper
	// Files on hosts (files.go): where each terminal on a host connects, by terminal (plain shells
	// and keepers alike), each connection's files, and the transfers running, by id.
	hostOf    map[uint64]*cpb.Destination
	fileHosts map[*sshc.Client]*fileHost
	// This device's own files (Destination.this_device), opened once.
	deviceFiles fileHost
	hostNames   map[*sshc.Client]*hostFactsRead
	transfers   map[uint64]context.CancelFunc
	// The listing key (hosts.go), by host as Hop.Label names it: hosts it was put on in this run,
	// and hosts that turned it down, not tried again until it is put there.
	listingPut     map[string]string // by host: the keys put there in this run, their blobs joined
	listingRefused map[string]bool
	// The listing keys of the user's other devices (SetListingKeys), put beside this device's own.
	listingKeys []string
	// The keys taken off the user's hosts (SetRevokedKeys, hosts.go's takeOffRevoked), and by host
	// the set taken off there in this run, its blobs joined.
	revoked     []string
	revokedDone map[string]string
	// The hosts of teams someone else shares (SetTeamHosts), whose keys are left alone (leavesKeys);
	// teamHostsKnown is false until the app has said them whole (SetTeamHosts.complete), and every
	// host's keys are left alone until then.
	teamHosts      []*cpb.Destination
	teamHostsKnown bool
	// The keys being put on or taken off hosts in the background (goPutListingKey, goTakeOffRevoked):
	// Stop waits for them, which end once the pool's connections close, and none starts once
	// stopping is set.
	listingPuts sync.WaitGroup
	stopping    bool
	// Agents' page commands (pages.go): the Mac's own socket, and the commands the app has yet to
	// answer, by id.
	pagesHere       *pages.Listener
	pageWaits       map[uint64]chan *cpb.PageReply
	nextPageCommand uint64
	// The ports of hosts opened here (forwards.go), by the app's id.
	forwards map[uint64]*forward
	// The file manager's changes, counts and searches running (folders.go, lookups.go), by the
	// app's id: what stops each; and the changes waiting for the user's answer to a name taken.
	fileOps   map[uint64]context.CancelFunc
	nameTaken map[uint64]chan *cpb.AnswerNameTaken
	// thumbnailSlots holds a token per thumbnail being made (lookups.go).
	thumbnailSlots chan struct{}
}

// terminal is one terminal the app opened.
type terminal struct {
	id    uint64
	host  *termhost.Terminal
	pacer atomic.Pointer[termhost.Pacer]
	bell  atomic.Bool

	infoMu     sync.Mutex
	title, dir string

	// The keeper holding its program (empty: none) and, for one on a host, the connection it is
	// attached over: an agent's page command names its shell by its keeper (pages.go).
	keeperID string
	client   *sshc.Client
}

// New starts a core whose messages go to out.
func New(out func([]byte)) *Core {
	c := &Core{out: out, queue: make(chan []byte, queueLength), tasks: make(chan func(), queueLength), done: make(chan struct{}),
		terminals: map[uint64]*terminal{}, opening: map[uint64][]*cpb.AppToCore{}, usedIDs: map[uint64]bool{},
		sizes:        map[uint64][2]int{},
		arrangements: map[uint64]string{},
		environment:  os.Environ(), connecting: map[uint64]*connecting{}, questions: map[uint64]chan *cpb.Answer{},
		remotes: map[uint64]*remote{}, hostKeepers: map[*sshc.Client]*hostKeeper{},
		hostOf: map[uint64]*cpb.Destination{}, fileHosts: map[*sshc.Client]*fileHost{},
		hostNames: map[*sshc.Client]*hostFactsRead{}, listingPut: map[string]string{}, listingRefused: map[string]bool{},
		revokedDone: map[string]string{},
		transfers:   map[uint64]context.CancelFunc{}, forwards: map[uint64]*forward{},
		fileOps: map[uint64]context.CancelFunc{}, nameTaken: map[uint64]chan *cpb.AnswerNameTaken{},
		thumbnailSlots: make(chan struct{}, thumbnailsAtOnce), pageWaits: map[uint64]chan *cpb.PageReply{}}
	c.ctx, c.cancel = context.WithCancel(context.Background())
	go c.dispatch()
	return c
}

// Send queues one AppToCore message; the bytes are copied.
func (c *Core) Send(b []byte) {
	msg := append([]byte(nil), b...)
	select {
	case c.queue <- msg:
	case <-c.done:
	}
}

// Stop lets go of every terminal and leaves each program to its keeper, then stops the core. Once
// it returns, out is never called again.
func (c *Core) Stop() {
	c.stop.Do(func() {
		// Taking outMu waits for a call of out in progress; none follows.
		c.outMu.Lock()
		c.closed = true
		c.outMu.Unlock()
		close(c.done)
		c.cancel()
		c.mu.Lock()
		terminals := c.terminals
		c.terminals = map[uint64]*terminal{}
		c.mu.Unlock()
		for _, t := range terminals {
			if p := t.pacer.Load(); p != nil {
				p.Stop()
			}
			t.host.Detach()
		}
		c.stopForwards()
		c.mu.Lock()
		here := c.pagesHere
		c.pagesHere = nil
		c.mu.Unlock()
		if here != nil {
			here.Close()
		}
		c.pool.Close()
		c.mu.Lock()
		c.stopping = true
		c.mu.Unlock()
		c.listingPuts.Wait()
	})
}

func (c *Core) dispatch() {
	for {
		select {
		case <-c.done:
			return
		case f := <-c.tasks:
			f()
		case b := <-c.queue:
			var m cpb.AppToCore
			if err := proto.Unmarshal(b, &m); err != nil {
				c.log(cpb.Log_LEVEL_ERROR, "a message from the app could not be read: "+err.Error())
				continue
			}
			c.handle(&m)
		}
	}
}

// post runs f on the dispatcher, after what it is doing.
func (c *Core) post(f func()) {
	select {
	case c.tasks <- f:
	case <-c.done:
	}
}

func (c *Core) handle(m *cpb.AppToCore) {
	if r := m.GetResize(); r != nil {
		c.wantSize(r.GetTerminalId(), int(r.GetColumns()), int(r.GetRows()))
	}
	if id := terminalOf(m); id != 0 {
		// Closing a terminal still connecting stops the connecting, which may wait on the user.
		if m.GetClose() != nil || m.GetDetach() != nil {
			c.cancelConnect(id)
		}
		if c.hold(id, m) {
			return
		}
	}
	switch k := m.GetKind().(type) {
	case *cpb.AppToCore_Start:
		c.onStart(k.Start)
	case *cpb.AppToCore_OpenLocal:
		c.onOpenLocal(k.OpenLocal)
	case *cpb.AppToCore_Input:
		if t := c.terminal(k.Input.GetTerminalId()); t != nil {
			t.host.Input(k.Input)
		}
	case *cpb.AppToCore_Resize:
		if t := c.terminal(k.Resize.GetTerminalId()); t != nil {
			t.host.Resize(int(k.Resize.GetColumns()), int(k.Resize.GetRows()))
		}
	case *cpb.AppToCore_Ack:
		if t := c.terminal(k.Ack.GetTerminalId()); t != nil {
			if p := t.pacer.Load(); p != nil {
				p.Ack(k.Ack.GetSeq())
			}
		}
	case *cpb.AppToCore_Write:
		if t := c.terminal(k.Write.GetTerminalId()); t != nil {
			if k.Write.GetPaste() {
				t.host.Paste(string(k.Write.GetData()))
			} else {
				t.host.Write(k.Write.GetData())
			}
		}
	case *cpb.AppToCore_HostKeys:
		go c.onHostKeys(k.HostKeys)
	case *cpb.AppToCore_RemoveKeys:
		go c.onRemoveKeys(k.RemoveKeys)
	case *cpb.AppToCore_OwnDevicesOnHost:
		go c.onOwnDevicesOnHost(k.OwnDevicesOnHost)
	case *cpb.AppToCore_Take:
		if t := c.terminal(k.Take.GetTerminalId()); t != nil {
			t.host.Take()
		}
	case *cpb.AppToCore_Close:
		c.release(k.Close.GetTerminalId(), true)
	case *cpb.AppToCore_Detach:
		c.release(k.Detach.GetTerminalId(), false)
	case *cpb.AppToCore_Colors:
		colors := colorsOf(k.Colors)
		c.mu.Lock()
		c.colors, c.hasColors = colors, true
		terminals := make([]*terminal, 0, len(c.terminals))
		for _, t := range c.terminals {
			terminals = append(terminals, t)
		}
		c.mu.Unlock()
		for _, t := range terminals {
			t.host.SetColors(colors)
		}
	case *cpb.AppToCore_StartOver:
		if t := c.terminal(k.StartOver.GetTerminalId()); t != nil {
			if p := t.pacer.Load(); p != nil {
				p.StartOver()
			}
		}
	case *cpb.AppToCore_OpenHost:
		c.onOpenHost(k.OpenHost)
	case *cpb.AppToCore_OpenTelnet:
		c.onOpenTelnet(k.OpenTelnet)
	case *cpb.AppToCore_ListSerialPorts:
		go c.onListSerialPorts(k.ListSerialPorts)
	case *cpb.AppToCore_Answer:
		c.onAnswer(k.Answer)
	case *cpb.AppToCore_ListHosts:
		go c.onListHosts(k.ListHosts)
	case *cpb.AppToCore_ForgetHostKey:
		c.onForgetHostKey(k.ForgetHostKey)
	case *cpb.AppToCore_CheckConnections:
		go c.checkConnections()
	case *cpb.AppToCore_ListKept:
		go c.onListKept(k.ListKept)
	case *cpb.AppToCore_RemoveKept:
		go c.onRemoveKept(k.RemoveKept)
	case *cpb.AppToCore_PageReply:
		c.onPageReply(k.PageReply)
	case *cpb.AppToCore_SetListingKeys:
		c.mu.Lock()
		c.listingKeys = append([]string(nil), k.SetListingKeys.GetKeys()...)
		start := c.start
		c.mu.Unlock()
		// Keys that arrive while a key's login is open on a host go on it now, not at its next
		// login: iCloud brings them minutes after launch on the Mac, whose connections outlive that.
		c.putListingKeysOnOpen(start)
	case *cpb.AppToCore_SetTeamHosts:
		c.mu.Lock()
		c.teamHosts = k.SetTeamHosts.GetHosts()
		c.teamHostsKnown = k.SetTeamHosts.GetComplete()
		start := c.start
		c.mu.Unlock()
		// The listing keys held back from a login made before the app said its teams' hosts whole,
		// judged by the list now.
		c.putListingKeysOnOpen(start)
	case *cpb.AppToCore_SetRevokedKeys:
		c.mu.Lock()
		c.revoked = append([]string(nil), k.SetRevokedKeys.GetBlobs()...)
		start := c.start
		c.mu.Unlock()
		// A key revoked now comes off the hosts a login is open to, not at their next login.
		c.takeOffRevokedOnOpen(start)
	case *cpb.AppToCore_SetDeviceKeys:
		c.mu.Lock()
		if c.start != nil {
			start := proto.CloneOf(c.start)
			start.DeviceKey = k.SetDeviceKeys.GetDeviceKey()
			start.RetiredDeviceKeys = k.SetDeviceKeys.GetRetiredDeviceKeys()
			start.ListingKey = k.SetDeviceKeys.GetListingKey()
			c.start = start
		}
		// The new listing key is on no host yet, and no host has turned it down.
		c.listingPut = map[string]string{}
		c.listingRefused = map[string]bool{}
		c.mu.Unlock()
	case *cpb.AppToCore_SetDeviceName:
		c.mu.Lock()
		if c.start != nil {
			start := proto.CloneOf(c.start)
			start.DeviceName = k.SetDeviceName.GetName()
			c.start = start
		}
		c.mu.Unlock()
	case *cpb.AppToCore_TrustHostKeys:
		c.onTrustHostKeys(k.TrustHostKeys)
	case *cpb.AppToCore_Upload:
		c.onUpload(k.Upload)
	case *cpb.AppToCore_Download:
		c.onDownload(k.Download)
	case *cpb.AppToCore_CancelTransfer:
		c.onCancelTransfer(k.CancelTransfer)
	case *cpb.AppToCore_FindRemotePaths:
		go c.onFindRemotePaths(k.FindRemotePaths)
	case *cpb.AppToCore_ReadSshFolder:
		go c.onReadSSHFolder(k.ReadSshFolder)
	case *cpb.AppToCore_Triggers:
		c.onTriggers(k.Triggers)
	case *cpb.AppToCore_SetArrangement:
		c.onSetArrangement(k.SetArrangement)
	case *cpb.AppToCore_SetFront:
		c.onSetFront(k.SetFront)
	case *cpb.AppToCore_PushCommand:
		go c.onPushCommand(k.PushCommand)
	case *cpb.AppToCore_StartForward:
		go c.onStartForward(k.StartForward)
	case *cpb.AppToCore_StopForward:
		c.onStopForward(k.StopForward)
	case *cpb.AppToCore_ListFolder:
		go c.onListFolder(k.ListFolder)
	case *cpb.AppToCore_FileOp:
		c.onFileOp(k.FileOp)
	case *cpb.AppToCore_CancelFileOp:
		c.onCancelFileOp(k.CancelFileOp)
	case *cpb.AppToCore_AnswerNameTaken:
		c.onAnswerNameTaken(k.AnswerNameTaken)
	case *cpb.AppToCore_GetInfo:
		c.onGetInfo(k.GetInfo)
	case *cpb.AppToCore_SearchFiles:
		c.onSearchFiles(k.SearchFiles)
	case *cpb.AppToCore_ListPlaces:
		go c.onListPlaces(k.ListPlaces)
	case *cpb.AppToCore_MakeThumbnail:
		go c.onMakeThumbnail(k.MakeThumbnail)
	case *cpb.AppToCore_ReadFile:
		go c.onReadFile(k.ReadFile)
	case *cpb.AppToCore_WriteFile:
		go c.onWriteFile(k.WriteFile)
	case *cpb.AppToCore_CheckPattern:
		_, err := regexp.Compile(k.CheckPattern.GetPattern())
		checked := &cpb.PatternChecked{RequestId: k.CheckPattern.GetRequestId()}
		if err != nil {
			checked.Error = err.Error()
		}
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_PatternChecked{PatternChecked: checked}})
	}
}

// terminalOf names the terminal a message is for, or 0 for a message that is for none (or opens one).
func terminalOf(m *cpb.AppToCore) uint64 {
	switch k := m.GetKind().(type) {
	case *cpb.AppToCore_Input:
		return k.Input.GetTerminalId()
	case *cpb.AppToCore_Resize:
		return k.Resize.GetTerminalId()
	case *cpb.AppToCore_Ack:
		return k.Ack.GetTerminalId()
	case *cpb.AppToCore_Write:
		return k.Write.GetTerminalId()
	case *cpb.AppToCore_Close:
		return k.Close.GetTerminalId()
	case *cpb.AppToCore_Detach:
		return k.Detach.GetTerminalId()
	case *cpb.AppToCore_StartOver:
		return k.StartOver.GetTerminalId()
	case *cpb.AppToCore_Triggers:
		return k.Triggers.GetTerminalId()
	case *cpb.AppToCore_Take:
		return k.Take.GetTerminalId()
	}
	return 0
}

// hold keeps a message for a terminal that is still opening, and reports whether it did.
func (c *Core) hold(id uint64, m *cpb.AppToCore) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	held, ok := c.opening[id]
	if ok {
		c.opening[id] = append(held, m)
	}
	return ok
}

// opened ends terminal id's opening: what was held for it is applied in order (attached), or
// dropped. It runs on the dispatcher, so nothing for the terminal can come between.
func (c *Core) opened(id uint64) {
	c.mu.Lock()
	held := c.opening[id]
	delete(c.opening, id)
	c.mu.Unlock()
	for _, m := range held {
		c.handle(m)
	}
}

func (c *Core) terminal(id uint64) *terminal {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.terminals[id]
}

// onStart takes the app's settings, finds this Mac's keepers and answers Ready.
func (c *Core) onStart(s *cpb.Start) {
	ready := &cpb.Ready{}
	if s.GetCrashFile() != "" {
		ready.PreviousCrash = takePreviousCrash(s.GetCrashFile())
		if f, err := os.OpenFile(s.GetCrashFile(), os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600); err == nil {
			if err := debug.SetCrashOutput(f, debug.CrashOptions{}); err != nil {
				c.log(cpb.Log_LEVEL_ERROR, "the crash report file could not be set: "+err.Error())
			}
			f.Close() // SetCrashOutput keeps its own descriptor
		}
	}
	if limit := s.GetMemoryLimit(); limit > 0 {
		debug.SetMemoryLimit(int64(min(limit, uint64(1<<62))))
	}
	c.mu.Lock()
	c.start = s
	if env := s.GetEnvironment(); len(env) > 0 {
		c.environment = slices.Clone(env)
	}
	c.mu.Unlock()
	if s.GetKeeperPath() == "" {
		ready.LocalUnavailable = "this device runs no local shells"
	} else {
		dir, err := c.keepersPlace(s)
		if err != nil {
			ready.LocalUnavailable = err.Error()
		} else {
			c.mu.Lock()
			c.keepersDir = dir
			if folder := s.GetKeeperPrograms(); folder != "" {
				programs := &keeperprogram.Programs{Dir: folder, Source: s.GetKeeperPath(), Build: s.GetBuild()}
				c.programs = programs
				go func() {
					if err := programs.Clean(); err != nil {
						c.log(cpb.Log_LEVEL_ERROR, "older keeper programs could not be removed: "+err.Error())
					}
				}()
			}
			c.mu.Unlock()
			c.listenPages(dir, s.GetDeviceId())
			ready.Machine = thisMachine()
			for _, d := range ownKeepers(dir) {
				ready.Kept = append(ready.Kept, keptTerminal(d, ""))
			}
		}
	}
	c.mu.Lock()
	c.localErr = ready.LocalUnavailable
	c.mu.Unlock()
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Ready{Ready: ready}})
	if s.GetKnownHosts() != "" {
		c.sendTrustedKeys(c.knownHosts(s), 0)
	}
}

// keptTerminal is a keeper's description as the app hears it, with the program running in it when
// it was listed ("" when not read).
func keptTerminal(d keeper.Description, program string) *pb.KeptTerminal {
	k := &pb.KeptTerminal{KeeperId: d.KeeperID, Title: d.Meta.Title, WorkingDirectory: d.Meta.Directory,
		Exited: d.Exited, RestorationId: d.Meta.RestorationID, Program: program, Started: d.Started,
		HeldBy: d.Meta.Client, HeldById: d.Meta.ClientID, Attached: d.Attached, Preview: d.Preview,
		FullScreen: d.FullScreen, ScreenTitle: d.ScreenTitle, Watchers: peersOf(d.Watchers), Origin: d.Meta.Origin,
		Arrangement: d.Meta.Arrangement,
		Status:      d.Status, StatusKind: d.StatusKind, Push: d.Push}
	if d.Exit != nil {
		k.ExitCode, k.ExitSignal = int32(d.Exit.Code), d.Exit.Signal
	}
	return k
}

// peersOf is clients of a keeper as the app hears them.
func peersOf(who []keeper.Who) []*pb.TerminalPeer {
	var out []*pb.TerminalPeer
	for _, w := range who {
		out = append(out, &pb.TerminalPeer{Client: w.Client, ClientId: w.ClientID})
	}
	return out
}

// presentMessage is a keeper's Present as the app hears it.
func presentMessage(p keeper.Present) *pb.TerminalPresent {
	m := &pb.TerminalPresent{Holding: p.Holding, Watchers: peersOf(p.Watchers)}
	if p.Holder != nil {
		m.Holder = &pb.TerminalPeer{Client: p.Holder.Client, ClientId: p.Holder.ClientID}
	}
	return m
}

// takePreviousCrash returns the previous run's crash report and clears it.
func takePreviousCrash(path string) string {
	b, err := os.ReadFile(path)
	if err != nil || len(b) == 0 {
		return ""
	}
	_ = os.Remove(path)
	return string(b)
}

// onOpenLocal opens a terminal on this Mac, on a goroutine of its own: starting a keeper waits for
// it to be ready.
func (c *Core) onOpenLocal(o *pb.TerminalOpen) {
	id := o.GetTerminalId()
	c.wantSize(id, int(o.GetColumns()), int(o.GetRows()))
	c.mu.Lock()
	start, dir, localErr := c.start, c.keepersDir, c.localErr
	reused := id == 0 || c.usedIDs[id]
	if !reused {
		c.usedIDs[id] = true
		c.opening[id] = nil
	}
	c.mu.Unlock()
	fail := func(err error) {
		c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_OpenFailed{OpenFailed: err.Error()}})
		c.post(func() { c.opened(id) })
	}
	switch {
	case reused:
		c.log(cpb.Log_LEVEL_ERROR, fmt.Sprintf("terminal id %d is zero or was used before", id))
		return
	case start == nil:
		fail(errors.New("the core was not started"))
		return
	case localErr != "":
		fail(errors.New(localErr))
		return
	}
	triggers, err := compileTriggers(o.GetTriggers())
	if err != nil {
		fail(err)
		return
	}
	go func() {
		conn, err := c.localConn(start, dir, o)
		if err != nil {
			if adopt := o.GetAdopt(); adopt != "" && !keeperIn(keeper.List(dir), adopt) {
				// Gone: closed by another device, ended, or killed — as its keeper left word.
				gone := &cpb.KeeperGone{TerminalId: id}
				for _, end := range keeper.Ends(dir) {
					if end.KeeperID == adopt {
						gone.End = keeperEnd(&end)
					}
				}
				c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_KeeperGone{KeeperGone: gone}})
			}
			fail(err)
			return
		}
		c.attach(id, attachment{keeperID: conn.Hello.KeeperID, link: conn, info: termhost.KeeperInfo(conn),
			triggers: triggers, restorationID: o.GetRestorationId(), watch: o.GetJoin() && o.GetAdopt() != ""})
		c.post(func() { c.opened(id) })
	}()
}

// keepersPlace is this device's keepers' folder (keeper.Place), the variable that moves it read from
// the app's environment (Start.environment), not the process's, which keeper.Place reads.
func (c *Core) keepersPlace(s *cpb.Start) (string, error) {
	if name := s.GetKeepersOverride(); name != "" {
		if dir := c.getenv(name); dir != "" {
			return dir, keeper.EnsurePrivateDir(dir)
		}
	}
	return keeper.Place{AppSupportName: s.GetKeepersFolder(), TempName: "spectashell"}.Dir()
}

// keeperIn says whether keeper id is among listed and its program still runs.
func keeperIn(listed []keeper.Description, id string) bool {
	for _, d := range listed {
		if d.KeeperID == id && !d.Exited {
			return true
		}
	}
	return false
}

// localConn starts a keeper for o's program, or connects to the one o adopts — to watch, when o
// joins it.
func (c *Core) localConn(start *cpb.Start, dir string, o *pb.TerminalOpen) (*keeper.Conn, error) {
	if adopt := o.GetAdopt(); adopt != "" {
		if o.GetJoin() {
			return keeper.DialJoin(keeper.SocketPath(dir, adopt))
		}
		return keeper.Dial(keeper.SocketPath(dir, adopt))
	}
	id, err := keeper.NewID()
	if err != nil {
		return nil, err
	}
	extra := map[string]string{}
	for k, v := range o.GetEnvironment() {
		extra[k] = v
	}
	if v := start.GetAppVersion(); v != "" {
		extra["TERM_PROGRAM_VERSION"] = v
	}
	// The shell's keeper, for a page command run in it (pages/shell.go), and the keepers' folder when
	// the app put it elsewhere: the shell keeps nothing else of the app's environment
	// (termhost.TerminalEnv).
	extra[pages.KeeperVariable] = id
	if name := start.GetKeepersOverride(); name != "" {
		if dir := c.getenv(name); dir != "" {
			extra[name] = dir
		}
	}
	var conn *keeper.Conn
	err = c.withKeeperProgram(start, func(program string) error {
		// A console names the keeper program by its name (hostkeeper.Itself): this Mac's is the
		// one the keeper runs.
		launch := termhost.Launch{Argv: hostkeeper.KeeperProgram(o.GetArgv(), program),
			Dir: o.GetWorkingDirectory(),
			Env: shellEnv(c.environment, start.GetPreferredLanguages()), TermProgram: start.GetAppName(), Extra: extra}
		if o.GetShellIntegration() {
			launch.IntegrationDir = start.GetIntegrationDir()
		}
		prog, err := termhost.Prepare(launch)
		if err != nil {
			return err
		}
		conn, err = keeper.Start([]string{program, "keep"}, keeper.Config{
			Socket: keeper.SocketPath(dir, id), KeeperID: id,
			Path: prog.Path, Argv: prog.Argv, Dir: prog.Dir, Env: prog.Env,
			Columns: int(o.GetColumns()), Rows: int(o.GetRows()),
			Meta: keeper.Meta{Owner: start.GetAppName(), Persist: o.GetPersist(), RestorationID: o.GetRestorationId(),
				Origin: o.GetOrigin(), StartedBy: startedBy(start)},
			Build: start.GetBuild(),
		}, keeperStartup)
		return err
	})
	return conn, err
}

// withKeeperProgram calls f with the keeper program a local shell's keeper is to run: the copy of
// the app's for this build (keeperprogram), kept from removal until f returns, or the app's own
// when the app gave no folder for copies.
func (c *Core) withKeeperProgram(start *cpb.Start, f func(program string) error) error {
	c.mu.Lock()
	programs := c.programs
	c.mu.Unlock()
	if programs == nil {
		return f(start.GetKeeperPath())
	}
	return programs.Run(f)
}

// attachment is what a terminal runs on.
type attachment struct {
	link termhost.Link
	info termhost.LinkInfo
	// The keeper holding the program, and for one on a host, the host's boot.
	keeperID, hostBoot string
	triggers           []term.Trigger
	restorationID      string
	// A terminal on a host (hosts.go): a lost link to its keeper connects again by itself.
	remote *remote
	// For a terminal on a host, what the host says of itself (hostFactsOf); empty: this machine's.
	host hostFacts
	// For a terminal on a host, the connection it is attached over; nil: this machine's.
	client *sshc.Client
	// watch: the link joined its keeper to watch (TerminalOpen.join, engine/Docs/KEEPER.md §2.1).
	watch bool
}

// attach runs terminal id on a.link and starts sending its frames. A terminal attached before
// under the same id — a keeper's on a host, whose link was lost — is replaced.
func (c *Core) attach(id uint64, a attachment) {
	keeperID, link, info, triggers, restorationID := a.keeperID, a.link, a.info, a.triggers, a.restorationID
	t := &terminal{id: id, keeperID: keeperID, client: a.client}
	c.mu.Lock()
	start, colors, hasColors := c.start, c.colors, c.hasColors
	c.mu.Unlock()
	if !hasColors {
		colors = term.DefaultColors(false)
	}
	t.title, t.dir = info.Meta.Title, info.Meta.Directory
	// changed runs on the terminal's reader goroutine. Until the pacer is stored — after t.host is
	// set, so a stored pacer means a set host — changes wait for the call below, which covers them.
	changed := func() {
		p := t.pacer.Load()
		if p == nil {
			return
		}
		if t.bell.Swap(false) {
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Bell{Bell: &pb.TerminalBell{}}})
		}
		c.noteInfo(t)
		p.Changed()
	}
	cfg := termhost.Config{
		Colors:   colors,
		Name:     start.GetAppName(),
		Hostname: a.host.name,
		Client:   start.GetDeviceName(),
		ClientID: start.GetDeviceId(),
		OnChange: changed,
		OnExit: func(code int, signal string) {
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Exited{Exited: &pb.TerminalExited{
				ExitCode: int32(code), Signal: signal}}})
		},
		OnLost: func(takenOver bool, err error) {
			lost := &cpb.Lost{TerminalId: id, TakenOver: takenOver}
			if err != nil && !takenOver {
				lost.Reason = err.Error()
			}
			if a.remote != nil && !takenOver && c.reconnecting(a.remote) {
				lost.Reconnecting = true
				c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Lost{Lost: lost}})
				go c.reconnect(id, a.remote)
				return
			}
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Lost{Lost: lost}})
		},
		OnClipboard: func(text string) {
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Clipboard{Clipboard: &cpb.Clipboard{Text: text}}})
		},
		OnNotify: func(title, body string) {
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Notification{Notification: &pb.TerminalNotification{
				Title: title, Body: body}}})
		},
		OnBell: func() { t.bell.Store(true) },
		OnStatus: func(st term.Status, restored bool) {
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Status{Status: statusMessage(st, restored)}})
		},
		OnCommandFinished: func(cf term.CommandFinished) {
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_CommandFinished{CommandFinished: commandMessage(cf)}})
		},
		Watch: a.watch,
		OnPresent: func(p keeper.Present) {
			if a.remote != nil {
				a.remote.watching.Store(!p.Holding)
			}
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Present{Present: presentMessage(p)}})
		},
		OnInfo: func(i keeper.Info) {
			// The shell is back in front: whatever said it was working or waiting has ended
			// (SiliconDesk's checkForegrounds).
			// A stored pacer means a set host (see changed above).
			if i.ProgramPID != 0 && i.ProgramPID == info.PID && t.pacer.Load() != nil {
				t.host.EndActive()
			}
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Info{Info: infoMessage(i)}})
		},
		Triggers: triggers,
		OnTriggered: func(h term.Triggered) {
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Triggered{Triggered: &pb.TerminalTriggered{
				Id: h.ID, Line: h.Line}}})
		},
	}
	t.host = termhost.Attach(link, info, cfg)
	if size, ok := c.wantedSize(id); ok {
		// The pane's size, not the keeper's last client's (Core.sizes); nothing when they agree.
		t.host.Resize(size[0], size[1])
	}
	if restorationID != "" {
		t.host.RememberRestorationID(restorationID)
	}
	c.mu.Lock()
	select {
	case <-c.done:
		c.mu.Unlock()
		t.host.Detach() // the core stopped while the keeper started
		return
	default:
	}
	if a.remote != nil && a.remote.closed {
		c.mu.Unlock()
		t.host.Detach() // the app closed it while it connected again
		return
	}
	old := c.terminals[id]
	c.terminals[id] = t
	// Read once t is stored: a SetArrangement after this finds t, one before left its arrangement
	// here, so none is missed (one told twice is written once, termhost comparing).
	arrangement, arranged := c.arrangements[id]
	c.mu.Unlock()
	if arranged {
		t.host.RememberArrangement(arrangement)
	}
	// A keeper attached while the device is in front knows at once (08-PUSH.md §4.2).
	c.frontNow(t)
	if old != nil {
		// The terminal's earlier link, which was lost: its program is the keeper's, not ended.
		if p := old.pacer.Load(); p != nil {
			p.Stop()
		}
		old.host.Detach()
	}
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Opened{Opened: &cpb.Opened{TerminalId: id, KeeperId: keeperID,
		HostBoot: a.hostBoot, HostSystem: a.host.system, HostHome: a.host.home,
		HostPlatform: a.host.platform, HostOs: a.host.os, HostMachine: a.host.machine,
		LoginUser: a.host.user, KeeperOrigin: info.Meta.Origin, KeeperStartedById: startedByID(info.Meta),
		KeeperPushes: info.Push}}})
	p := termhost.NewPacer(t.host, id, func(f *pb.TerminalFrame) {
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Frame{Frame: f}})
	})
	if info.Meta.Title != "" {
		c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Title{Title: info.Meta.Title}})
	}
	if info.Meta.Directory != "" {
		c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_WorkingDirectory{WorkingDirectory: info.Meta.Directory}})
	}
	t.pacer.Store(p)
	// Changes between the pacer's first frame and its being stored above would otherwise wait for
	// the next one.
	changed()
}

// noteInfo sends the title and folder the program reported when they changed, and tells its
// keeper.
func (c *Core) noteInfo(t *terminal) {
	title, dir := t.host.Info()
	t.infoMu.Lock()
	changed := title != t.title || dir != t.dir
	oldTitle, oldDir := t.title, t.dir
	t.title, t.dir = title, dir
	t.infoMu.Unlock()
	if !changed {
		return
	}
	t.host.Remember(title, dir)
	if title != oldTitle {
		c.event(t.id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_Title{Title: title}})
	}
	if dir != oldDir && dir != "" {
		c.event(t.id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_WorkingDirectory{WorkingDirectory: dir}})
	}
}

// wantSize remembers the size terminal id's pane asks for; a size of nothing (0) is no ask.
func (c *Core) wantSize(id uint64, cols, rows int) {
	if id == 0 || cols <= 0 || rows <= 0 {
		return
	}
	c.mu.Lock()
	c.sizes[id] = [2]int{cols, rows}
	c.mu.Unlock()
}

// wantedSize is the size terminal id's pane last asked for.
func (c *Core) wantedSize(id uint64) ([2]int, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	size, ok := c.sizes[id]
	return size, ok
}

// release lets go of a terminal: hangup ends its program, else it is left to its keeper.
func (c *Core) release(id uint64, hangup bool) {
	c.mu.Lock()
	t := c.terminals[id]
	delete(c.terminals, id)
	delete(c.sizes, id)
	delete(c.arrangements, id)
	rm := c.remotes[id]
	delete(c.remotes, id)
	delete(c.hostOf, id)
	if rm != nil {
		rm.closed = true
	}
	c.mu.Unlock()
	if rm != nil {
		rm.cancel()
		if hangup && rm.lost.Load() {
			// Closed while its link was lost: the keeper on the host is hung up, the host reached
			// again for it (hangUpClosed).
			go c.hangUpClosed(rm)
		}
	}
	if t == nil {
		return
	}
	if p := t.pacer.Load(); p != nil {
		p.Stop()
	}
	if hangup {
		t.host.Close()
	} else {
		t.host.Detach()
	}
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Closed{Closed: &pb.TerminalClosed{TerminalId: id}}})
}

func (c *Core) event(id uint64, e *pb.TerminalEvent) {
	e.TerminalId = id
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Event{Event: e}})
}

func (c *Core) log(level cpb.Log_Level, message string) {
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Log{Log: &cpb.Log{Level: level, Message: message}}})
}

func (c *Core) send(m *cpb.CoreToApp) {
	b, err := proto.Marshal(m)
	if err != nil {
		return
	}
	c.outMu.Lock()
	defer c.outMu.Unlock()
	if c.closed {
		return
	}
	c.out(b)
}
