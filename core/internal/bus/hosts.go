// hosts.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-12-13
//
// Purpose: terminals on hosts (Docs/design/02-CONNECTIONS.md §2): OpenHost connects over SSH
// (core/internal/sshc) and runs the host's shell as the terminal's link; what the connection needs
// from the user — a host key to trust, a password, a passphrase, a code, the device key's
// signature, putting the device key on the host — goes to the app as a Question and waits for its
// Answer (01-DESIGN.md §4.2); and the host book, read from ~/.ssh/config.
//
// Notes:
// - Each open connects on a goroutine of its own, as a local open does, and the messages for the
//   terminal are held meanwhile (bus.go) — except Close and Detach, which stop the connecting at
//   once (its questions are withdrawn) and are answered with Closed, so a pane closed at the
//   password prompt goes away.
// - A connection is shared by the terminals on one host (sshc.Pool): a second pane asks nothing.
// - After a login by password or code alone, with a device key, the user is asked whether to put
//   the device key on the host; yes adds it (sshc.InstallKey), a failure is logged and told, and
//   the terminal opens either way.
// - Every login takes the revoked keys of the user's devices off the host (SetRevokedKeys,
//   takeOffRevoked), and while this device's own keys are among them it puts no key anywhere
//   (06-SYNC.md §1).
// - Nothing typed is kept: an answer goes to the goroutine that asked and is dropped.
// - Keepers on hosts (Destination.keeper, 02-CONNECTIONS.md §3): the connection's first terminal
//   puts this build's spectashell-keeper on the host when it is not there (install.Ensure) and
//   reads the host's boot (hostKeeper, once per connection); each terminal is a keeper started
//   there, or one adopted, attached to over an exec channel (keeperssh.Attach) — or joined to watch
//   (keeperssh.Join, TerminalOpen.join, Docs/design/07-TEAMS.md §1). A keeper to adopt that is gone
//   is reported (KeeperGone), with whether the host restarted since it was seen and how it ended,
//   as it left word (keeper.End: closed by which device, its program's exit) — also when the host
//   refuses this device's login, which the listing key does not need (goneWithoutLogin). A command
//   that finds the program gone from the host after that — another device's app removed it — puts
//   it back and runs again (keeperssh.Program, restoreKeeper).
// - A terminal in a keeper on a host whose link is lost — the network, the host's sshd, a
//   sleeping Mac — connects again by itself (reconnect): at once, then after 1, 2, 4… up to 30
//   seconds, and at once again whenever the app asks for a check (CheckConnections, which first
//   closes the connections that do not answer within checkTimeout). It asks the user only what a
//   login needs. A login whose device key could not sign because the app was not in front
//   (sshc.ErrNotInFront: an iPhone locked, its app woken by a network change) is tried again not on
//   the timer but at the app's next check while in front (untilFront, 02-CONNECTIONS.md §4).
//   Once back, the same terminal id is attached anew and the keeper's replay rebuilds its screen;
//   a keeper found gone ends the trying.
// - A terminal closed while its link is lost has its keeper hung up: the host is reached again,
//   asking what its login needs, since the user closed it (hangUpClosed, 2026-10-29); a host that
//   cannot be reached within closeTimeout keeps the shell, to be found by a list. A terminal that
//   watched, or was opened to watch, never hangs the shell up: closing it only leaves.
// - A terminal that joined to watch, or watched when its link was lost, joins again; it takes the
//   keyboard back only when the user asks, so a teammate who holds it then keeps it.
// - Each attempt at connecting a terminal — the first and each one again — is told to the app as it
//   goes (ConnectProgress, through its asker): the connection's steps (sshc's trace), then the
//   keeper's — put on the host, started or found, attached — or the shell opened, and a last line
//   saying why it failed. A terminal sharing a connection another pane made says so instead.

//go:build unix

package bus

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"os/user"
	"path/filepath"
	"slices"
	"sort"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"golang.org/x/crypto/ssh"

	pb "github.com/kennss/spectashell-keeper/gen/terminal/v1"
	"github.com/kennss/spectashell-keeper/host/hostkeeper"
	"github.com/kennss/spectashell-keeper/keeper"
	"github.com/kennss/spectashell-keeper/term"
	"github.com/kennss/spectashell-keeper/termhost"
	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/install"
	"github.com/kennss/spectashell/core/internal/keeperssh"
	"github.com/kennss/spectashell/core/internal/sshc"
	"github.com/kennss/spectashell/core/internal/sshconfig"
)

const (
	// checkTimeout is how long a connection has to answer a check (CheckConnections).
	checkTimeout = 2 * time.Second
	// reconnectMax is the longest wait between attempts to connect a lost terminal again.
	reconnectMax = 30 * time.Second
	// closeTimeout is how long ending a shell closed while its link was lost may take, a question
	// to the user (Face ID, a password) included.
	closeTimeout = 2 * time.Minute
)

// remote is a terminal in a keeper on a host: where it connects, and its keeper.
type remote struct {
	dest     *cpb.Destination
	open     *pb.TerminalOpen
	start    *cpb.Start
	triggers []term.Trigger
	keeperID string
	hostBoot string
	ctx      context.Context
	cancel   context.CancelFunc
	// kick asks a reconnect waiting between attempts to try at once.
	kick chan struct{}
	// lost is set while its link is lost; closed (under Core.mu) once the app closed it.
	lost   atomic.Bool
	closed bool
	// watching: another client holds the keyboard (the keeper's Present).
	watching atomic.Bool
}

// joins says the terminal connects to its keeper to watch: it was opened so, or watched when its
// link was lost.
func (rm *remote) joins() bool { return rm.open.GetJoin() || rm.watching.Load() }

// hostKeeper is a connection's keeper: this build's, installed, and the host's boot.
type hostKeeper struct {
	once    sync.Once
	program keeperssh.Program
	boot    string
	err     error

	// restoring is held while the program is put back, so commands finding it gone at once put it
	// back once.
	restoring sync.Mutex
}

// connecting is a terminal whose connection is being made.
type connecting struct {
	cancel context.CancelFunc
	// closed: the app closed the terminal meanwhile, so the end is Closed, not a failure.
	closed bool
}

// onOpenHost connects terminal o.terminal to a host, on a goroutine of its own.
func (c *Core) onOpenHost(o *cpb.OpenHost) {
	open := o.GetTerminal()
	id := open.GetTerminalId()
	c.wantSize(id, int(open.GetColumns()), int(open.GetRows()))
	c.mu.Lock()
	start := c.start
	hostBoot := o.GetHostBoot()
	reused := id == 0 || c.usedIDs[id]
	var conn *connecting
	if !reused {
		c.usedIDs[id] = true
		c.opening[id] = nil
		ctx, cancel := context.WithCancel(c.ctx)
		conn = &connecting{cancel: cancel}
		c.connecting[id] = conn
		c.hostOf[id] = o.GetDestination()
		go c.connect(ctx, id, conn, start, open, o.GetDestination(), hostBoot)
	}
	c.mu.Unlock()
	if reused {
		c.log(cpb.Log_LEVEL_ERROR, fmt.Sprintf("terminal id %d is zero or was used before", id))
	}
}

func (c *Core) connect(ctx context.Context, id uint64, conn *connecting, start *cpb.Start, open *pb.TerminalOpen,
	d *cpb.Destination, hostBoot string) {
	defer conn.cancel()
	asker := newAsker(c, id)
	finish := func(err error) {
		c.mu.Lock()
		delete(c.connecting, id)
		closed := conn.closed
		c.mu.Unlock()
		switch {
		case err == nil:
		case closed:
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Closed{Closed: &pb.TerminalClosed{TerminalId: id}}})
		default:
			asker.failed(err)
			c.event(id, &pb.TerminalEvent{Kind: &pb.TerminalEvent_OpenFailed{OpenFailed: openFailure(err)}})
		}
		c.post(func() { c.opened(id) })
	}
	if start == nil {
		finish(errors.New("the core was not started"))
		return
	}
	triggers, err := compileTriggers(open.GetTriggers())
	if err != nil {
		finish(err)
		return
	}
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump(), ForwardAgent: d.GetForwardAgent()}, c.routeEnv(start))
	if err != nil {
		finish(err)
		return
	}
	dialer := c.dialer(start)
	dialed := false
	client, release, err := c.pool.Get(ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		dialed = true
		client, err := dialer.Dial(ctx, hops, asker)
		if err == nil {
			c.offerDeviceKey(ctx, asker, client, start, sshc.RouteKey(hops))
		}
		return client, err
	})
	if err == nil && !dialed {
		asker.progress(cpb.ConnectProgress_STAGE_LOGIN, "Using the connection to "+hops[len(hops)-1].Label()+
			" another pane opened")
	}
	if err != nil {
		var changed *sshc.HostKeyChangedError
		if errors.As(err, &changed) {
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_HostKeyChanged{HostKeyChanged: &cpb.HostKeyChanged{
				TerminalId: id, Host: changed.Host, Algorithm: changed.Key.Type(),
				Fingerprint: sshc.Fingerprint(changed.Key), TrustedFingerprint: sshc.Fingerprint(changed.Trusted)}}})
		}
		// A host that does not hold this device's key: the pane says how it gets there (06-SYNC.md §1).
		var refused *sshc.LoginRefusedError
		if errors.As(err, &refused) && refused.DeviceKey {
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_DeviceKeyRefused{DeviceKeyRefused: &cpb.DeviceKeyRefused{
				TerminalId: id, Host: refused.Hop.Label()}}})
		}
		if d.GetKeeper() && c.goneWithoutLogin(ctx, id, hops, start, open.GetAdopt(), hostBoot, asker, err) {
			err = errKeeperGone
		}
		finish(err)
		return
	}
	if d.GetKeeper() {
		rm := c.newRemote(id, d, open, start, triggers)
		a, err := c.openKeeper(ctx, id, client, release, rm, open.GetAdopt(), hostBoot, asker,
			hops[len(hops)-1].ForwardAgent)
		if err != nil {
			c.forgetRemote(id, rm)
			finish(err)
			return
		}
		c.attach(id, a)
		finish(nil)
		return
	}
	cols, rows := int(open.GetColumns()), int(open.GetRows())
	if cols <= 0 || rows <= 0 {
		cols, rows = 80, 24
	}
	asker.shell("Opening a shell")
	shell, err := sshc.OpenShell(client, release, sshc.ShellOptions{Columns: cols, Rows: rows,
		Env: remoteEnv(start), ForwardAgent: hops[len(hops)-1].ForwardAgent})
	if err != nil {
		finish(err)
		return
	}
	if ctx.Err() != nil { // closed while the shell started
		shell.Close()
		finish(ctx.Err())
		return
	}
	asker.shell("The shell is open")
	c.attach(id, attachment{link: shell, info: termhost.LinkInfo{Columns: cols, Rows: rows}, triggers: triggers,
		host: c.hostFactsOf(client)})
	finish(nil)
}

// remoteEnv is the environment a shell on a host is offered.
func remoteEnv(start *cpb.Start) map[string]string {
	env := map[string]string{"LANG": pickLocale(start.GetPreferredLanguages()), "COLORTERM": "truecolor",
		"TERM_PROGRAM": start.GetAppName()}
	if v := start.GetAppVersion(); v != "" {
		env["TERM_PROGRAM_VERSION"] = v
	}
	return env
}

// errKeeperGone is a keeper to attach to that is no longer on its host.
var errKeeperGone = errors.New("this shell is no longer on the host")

func (c *Core) newRemote(id uint64, d *cpb.Destination, open *pb.TerminalOpen, start *cpb.Start,
	triggers []term.Trigger) *remote {
	ctx, cancel := context.WithCancel(c.ctx)
	rm := &remote{dest: d, open: open, start: start, triggers: triggers, ctx: ctx, cancel: cancel,
		kick: make(chan struct{}, 1)}
	rm.watching.Store(open.GetJoin() && open.GetAdopt() != "")
	c.mu.Lock()
	c.remotes[id] = rm
	c.mu.Unlock()
	return rm
}

func (c *Core) forgetRemote(id uint64, rm *remote) {
	c.mu.Lock()
	if c.remotes[id] == rm {
		delete(c.remotes, id)
	}
	c.mu.Unlock()
	rm.cancel()
}

// openKeeper attaches to keeper adopt on client's host — or to a new one for rm's terminal when
// adopt is empty — installing the keeper there first when needed. release lets go of client.
//
// forward: the user forwards the agent to the host (Destination.forward_agent, ForwardAgent): a new
// shell names the keeper's agent link, and the attach points it at the agent this connection
// forwards (keeperssh.Attach) — never a watcher's join.
func (c *Core) openKeeper(ctx context.Context, id uint64, client *sshc.Client, release func(), rm *remote,
	adopt, hostBoot string, a *asker, forward bool) (attachment, error) {
	hk := c.hostKeeper(client, rm.start, a)
	if hk.err != nil {
		release()
		return attachment{}, hk.err
	}
	keeperID := adopt
	if adopt != "" {
		a.shell("Finding this shell's keeper %s on the host", shortKeeper(adopt))
		listed, err := keeperssh.List(client, hk.program)
		if err != nil {
			release()
			return attachment{}, err
		}
		if !listedKeeper(listed, adopt) {
			release()
			end := keeperssh.EndOf(listed, adopt)
			if end != nil {
				a.shell("The keeper is no longer on the host: %s", endSentence(end))
			} else {
				a.shell("The keeper is no longer on the host")
			}
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_KeeperGone{KeeperGone: &cpb.KeeperGone{TerminalId: id,
				HostRestarted: hostBoot != "" && listed.Boot != hostBoot, End: keeperEnd(end)}}})
			return attachment{}, errKeeperGone
		}
	} else {
		open := rm.open
		// The program asked for: a console (spectashell-keeper serial …, Docs/design/02-CONNECTIONS.md
		// §6), or, with none, the login shell. Until 2026-10-29 the argv was left out and every keeper
		// ran the shell.
		req := hostkeeper.StartRequest{Argv: open.GetArgv(), Dir: open.GetWorkingDirectory(),
			TermProgram:      rm.start.GetAppName(),
			ShellIntegration: open.GetShellIntegration(), Agent: forward,
			Columns: int(open.GetColumns()), Rows: int(open.GetRows()), Env: remoteEnv(rm.start),
			Meta: keeper.Meta{Owner: rm.start.GetAppName(), Persist: true, RestorationID: open.GetRestorationId(),
				Origin: open.GetOrigin(), StartedBy: startedBy(rm.start)}}
		delete(req.Env, "TERM_PROGRAM") // the keeper sets it from TermProgram
		delete(req.Env, "COLORTERM")
		if dir := open.GetWorkingDirectory(); dir != "" {
			a.shell("Starting a shell in a new keeper, in %s", dir)
		} else {
			a.shell("Starting a shell in a new keeper")
		}
		var err error
		if keeperID, err = keeperssh.Start(client, hk.program, req); err != nil {
			release()
			return attachment{}, err
		}
		a.shell("Started keeper %s", shortKeeper(keeperID))
	}
	if ctx.Err() != nil {
		release()
		return attachment{}, ctx.Err()
	}
	watch := adopt != "" && rm.joins()
	var conn *keeper.Conn
	var err error
	if watch {
		a.shell("Joining keeper %s to watch", shortKeeper(keeperID))
		conn, err = keeperssh.Join(client, hk.program, keeperID, release)
	} else {
		a.shell("Attaching to keeper %s", shortKeeper(keeperID))
		var forwardTo func(*ssh.Session) error
		if forward {
			forwardTo = client.ForwardAgentTo
		}
		conn, err = keeperssh.Attach(client, hk.program, keeperID, release, forwardTo)
	}
	if err != nil {
		return attachment{}, err
	}
	if watch {
		a.shell("Joined: watching the shell")
	} else {
		a.shell("Attached: the shell is open")
	}
	rm.keeperID, rm.hostBoot = keeperID, hk.boot
	c.mu.Lock()
	triggers := rm.triggers // onTriggers changes them under c.mu
	c.mu.Unlock()
	return attachment{keeperID: keeperID, hostBoot: hk.boot, link: conn, info: termhost.KeeperInfo(conn),
		host: c.hostFactsOf(client), client: client,
		triggers: triggers, restorationID: rm.open.GetRestorationId(), remote: rm, watch: watch}, nil
}

// goneWithoutLogin asks the host, with the listing key, whether the shell a pane adopts is still
// there, when the host refused this device's login (err); it tells the app a shell found gone, as
// openKeeper does, and says whether it was. A host this device cannot log in to otherwise leaves a
// pane for a shell closed there failing to connect at every launch (the M5 iPad's tab of a closed
// CalidaLab shell, 2026-10-25), though any device that put its listing key there can list it.
func (c *Core) goneWithoutLogin(ctx context.Context, id uint64, hops []sshc.Hop, start *cpb.Start, adopt,
	hostBoot string, a *asker, err error) bool {
	var refused *sshc.LoginRefusedError
	host := hops[len(hops)-1].Label()
	// Only the shell's own host: a jump that refused this device refuses the listing too.
	if adopt == "" || !errors.As(err, &refused) || refused.Hop.Label() != host {
		return false
	}
	a.progress(cpb.ConnectProgress_STAGE_LOGIN, openFailure(err))
	a.progress(cpb.ConnectProgress_STAGE_LOGIN, "Asking "+host+" with the listing key whether the shell is still there")
	listed, lerr := c.listWithListingKey(ctx, hops, start)
	switch {
	case lerr != nil:
		a.progress(cpb.ConnectProgress_STAGE_LOGIN, "The listing key could not list it either: "+openFailure(lerr))
		return false
	case listedKeeper(listed, adopt):
		a.progress(cpb.ConnectProgress_STAGE_LOGIN, "The shell still runs there; only this device cannot log in")
		return false
	}
	end := keeperssh.EndOf(listed, adopt)
	if end != nil {
		a.shell("The keeper is no longer on the host: %s", endSentence(end))
	} else {
		a.shell("The keeper is no longer on the host")
	}
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_KeeperGone{KeeperGone: &cpb.KeeperGone{TerminalId: id,
		HostRestarted: hostBoot != "" && listed.Boot != hostBoot, End: keeperEnd(end)}}})
	return true
}

// shortKeeper is a keeper's id as the log shows it: its first eight characters.
func shortKeeper(id string) string {
	if len(id) > 8 {
		return id[:8]
	}
	return id
}

func listedKeeper(listed hostkeeper.ListAnswer, id string) bool {
	for _, d := range listed.Keepers {
		if d.KeeperID == id && !d.Exited {
			return true
		}
	}
	return false
}

// hostKeeper is client's keeper: installed the first time it is asked for, with the host's boot.
func (c *Core) hostKeeper(client *sshc.Client, start *cpb.Start, a *asker) *hostKeeper {
	c.mu.Lock()
	hk := c.hostKeepers[client]
	if hk == nil {
		hk = &hostKeeper{}
		c.hostKeepers[client] = hk
		go func() { // forgotten with its connection
			<-client.Done()
			c.mu.Lock()
			delete(c.hostKeepers, client)
			c.mu.Unlock()
		}()
	}
	c.mu.Unlock()
	hk.once.Do(func() {
		if start.GetHostKeepers() == "" || start.GetBuild() == "" {
			hk.err = errors.New("this app carries no keeper for hosts")
			return
		}
		a.shell("Looking for spectashell-keeper %s on the host", start.GetBuild())
		var k install.Keeper
		if k, hk.err = install.Ensure(client, start.GetHostKeepers(), start.GetBuild()); hk.err != nil {
			return
		}
		if k.Installed {
			a.shell("Put spectashell-keeper %s (%s) on the host", start.GetBuild(), k.System)
		}
		hk.program = keeperssh.Program{Build: start.GetBuild(),
			Restore: func() error { return c.restoreKeeper(client, hk, start) }}
		listed, err := keeperssh.List(client, hk.program)
		if err != nil {
			hk.err = err
			return
		}
		hk.boot = listed.Boot
		go c.relayPages(client, hk.program, start)
	})
	return hk
}

// restoreKeeper puts hk's program back on client's host, where a command found it gone.
func (c *Core) restoreKeeper(client *sshc.Client, hk *hostKeeper, start *cpb.Start) error {
	hk.restoring.Lock()
	defer hk.restoring.Unlock()
	k, err := install.Ensure(client, start.GetHostKeepers(), hk.program.Build)
	if err != nil {
		return fmt.Errorf("putting spectashell-keeper %s back on the host: %w", hk.program.Build, err)
	}
	if k.Installed {
		c.log(cpb.Log_LEVEL_INFO, fmt.Sprintf("spectashell-keeper %s was gone from %s: put it back",
			hk.program.Build, client.Hop.Label()))
	}
	return nil
}

// reconnecting says whether rm's terminal is to connect again (it was not closed), and marks it lost.
func (c *Core) reconnecting(rm *remote) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if rm.closed {
		return false
	}
	rm.lost.Store(true)
	return true
}

// reconnect connects terminal id again until it is back, closed, or its keeper is gone.
func (c *Core) reconnect(id uint64, rm *remote) {
	delay := time.Second
	for {
		err := c.reattach(id, rm)
		switch {
		case err == nil:
			return
		case errors.Is(err, errKeeperGone):
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Lost{Lost: &cpb.Lost{TerminalId: id, Reason: err.Error()}}})
			return
		case rm.ctx.Err() != nil:
			return
		case errors.Is(err, sshc.ErrNotInFront):
			// On the timer, each attempt would log in to the host and fail the same way until the
			// user opened the app (the iPhone, 2026-11-27).
			c.log(cpb.Log_LEVEL_INFO, fmt.Sprintf("terminal %d: connecting again when the app is in front", id))
			if !c.untilFront(rm) {
				return
			}
			delay = time.Second
			continue
		}
		c.log(cpb.Log_LEVEL_INFO, fmt.Sprintf("terminal %d: connecting again failed: %v", id, err))
		select {
		case <-rm.ctx.Done():
			return
		case <-rm.kick:
		case <-time.After(delay):
		}
		delay = min(delay*2, reconnectMax)
	}
}

// untilFront waits for the app's next check while it is in front — CheckConnections, which kicks rm,
// sent as the app comes forward after SetFront — and says whether rm's terminal is still to connect
// again: false once it was closed. A check while the app is away (a network change in the
// background) is not one: the owner could not be asked then either.
func (c *Core) untilFront(rm *remote) bool {
	for {
		select {
		case <-rm.ctx.Done():
			return false
		case <-rm.kick:
		}
		c.mu.Lock()
		front := c.front
		c.mu.Unlock()
		if front {
			return true
		}
	}
}

// reattach makes one attempt at connecting rm's terminal again.
func (c *Core) reattach(id uint64, rm *remote) error {
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	d := rm.dest
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump(), ForwardAgent: d.GetForwardAgent()}, c.routeEnv(start))
	if err != nil {
		return err
	}
	asker := newAsker(c, id)
	dialer := c.dialer(start)
	dialed := false
	client, release, err := c.pool.Get(rm.ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		dialed = true
		return dialer.Dial(ctx, hops, asker)
	})
	if err != nil {
		if c.goneWithoutLogin(rm.ctx, id, hops, start, rm.keeperID, rm.hostBoot, asker, err) {
			err = errKeeperGone
		}
		asker.failed(err)
		return err
	}
	if !dialed {
		asker.progress(cpb.ConnectProgress_STAGE_LOGIN, "Using the connection to "+hops[len(hops)-1].Label()+
			" another pane opened")
	}
	a, err := c.openKeeper(rm.ctx, id, client, release, rm, rm.keeperID, rm.hostBoot, asker,
		hops[len(hops)-1].ForwardAgent)
	if err != nil {
		asker.failed(err)
		return err
	}
	rm.lost.Store(false)
	c.attach(id, a)
	return nil
}

// onRemoveKept ends the keeper of a shell that ended, on its host — logging in as opening a shell
// there does, asking what that asks — or on this Mac, and answers with KeptRemoved.
func (c *Core) onRemoveKept(r *cpb.RemoveKept) {
	answer := &cpb.KeptRemoved{RequestId: r.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_KeptRemoved{KeptRemoved: answer}}) }()
	c.mu.Lock()
	start, dir, localErr := c.start, c.keepersDir, c.localErr
	c.mu.Unlock()
	if start == nil {
		answer.Error = "the core was not started"
		return
	}
	id := r.GetKeeperId()
	if !keeper.ValidID(id) {
		answer.Error = "no such shell"
		return
	}
	ended := func(keepers []keeper.Description) error {
		for _, d := range keepers {
			if d.KeeperID == id {
				if !d.Exited {
					return errors.New("the shell still runs")
				}
				return nil
			}
		}
		return errors.New("the shell is no longer there")
	}
	if r.GetHere() {
		if localErr != "" {
			answer.Error = localErr
			return
		}
		if err := ended(keeper.List(dir)); err != nil {
			answer.Error = err.Error()
			return
		}
		conn, err := keeper.Dial(keeper.SocketPath(dir, id))
		if err != nil {
			answer.Error = err.Error()
			return
		}
		conn.Hangup(who(start))
		return
	}
	d := r.GetDestination()
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump()}, c.routeEnv(start))
	if err != nil {
		answer.Error = err.Error()
		return
	}
	asker := &asker{c: c}
	dialer := c.dialer(start)
	client, release, err := c.pool.Get(c.ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		client, err := dialer.Dial(ctx, hops, asker)
		if err == nil {
			c.offerDeviceKey(ctx, asker, client, start, sshc.RouteKey(hops))
		}
		return client, err
	})
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	hk := c.hostKeeper(client, start, nil)
	if hk.err != nil {
		release()
		answer.Error = hk.err.Error()
		return
	}
	listed, err := keeperssh.List(client, hk.program)
	if err != nil {
		release()
		answer.Error = err.Error()
		return
	}
	descriptions := make([]keeper.Description, len(listed.Keepers))
	for i, k := range listed.Keepers {
		descriptions[i] = k.Description
	}
	if err := ended(descriptions); err != nil {
		release()
		answer.Error = err.Error()
		return
	}
	conn, err := keeperssh.Attach(client, hk.program, id, release, nil)
	if err != nil {
		answer.Error = err.Error()
		return
	}
	conn.Hangup(who(start))
}

// hangUpClosed hangs up the keeper of a terminal closed while its link was lost: closing is the
// user's own doing, so the host is reached as a pane reaches it, asking what its login needs — on
// an iPhone or iPad, the device key's Face ID. Until 2026-10-29 it asked nothing (silent), and a
// host whose login asks, as every one does from an iPhone, kept the shell running after Close Tab.
func (c *Core) hangUpClosed(rm *remote) {
	if rm.keeperID == "" || rm.joins() {
		return // a watcher's close only leaves
	}
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	ctx, cancel := context.WithTimeout(c.ctx, closeTimeout)
	defer cancel()
	d := rm.dest
	failed := func(err error) {
		c.log(cpb.Log_LEVEL_INFO, fmt.Sprintf("the shell closed on %s still runs: %v", d.GetHost(), err))
	}
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump()}, c.routeEnv(start))
	if err != nil {
		failed(err)
		return
	}
	asker := &asker{c: c}
	dialer := c.dialer(start)
	client, release, err := c.pool.Get(ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		return dialer.Dial(ctx, hops, asker)
	})
	if err != nil {
		failed(err)
		return
	}
	hk := c.hostKeeper(client, start, nil)
	if hk.err != nil {
		release()
		failed(hk.err)
		return
	}
	conn, err := keeperssh.Attach(client, hk.program, rm.keeperID, release, nil)
	if err != nil {
		failed(err)
		return
	}
	conn.Hangup(who(start))
}

// silent answers no question: a connection made without the user, which fails if it needs one.
type silent struct{}

func (silent) TrustHostKey(context.Context, sshc.KeyQuestion) (bool, error) { return false, nil }
func (silent) Secret(context.Context, string, sshc.Secret) (string, error) {
	return "", sshc.ErrCancelled
}
func (silent) SignWithDeviceKey(context.Context, string, []byte) ([]byte, error) {
	return nil, sshc.ErrCancelled
}
func (silent) SignForwarded(context.Context, string, []byte, string) ([]byte, error) {
	return nil, sshc.ErrCancelled
}

// onListKept lists the shells kept on a host and answers with KeptOnHost.
func (c *Core) onListKept(l *cpb.ListKept) {
	answer := &cpb.KeptOnHost{RequestId: l.GetRequestId()}
	defer func() { c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_KeptOnHost{KeptOnHost: answer}}) }()
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		answer.Error = "the core was not started"
		return
	}
	if l.GetHere() {
		c.listHere(answer)
		return
	}
	d := l.GetDestination()
	hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
		Jump: d.GetJump()}, c.routeEnv(start))
	if err != nil {
		answer.Error = err.Error()
		return
	}
	// Quietly, with no connection to the host: the listing key, which needs no one, then the logins
	// that need no one either (an agent's key, a key file without a passphrase).
	if l.GetQuiet() && !c.pool.Holds(sshc.RouteKey(hops)) {
		if listed, err := c.listWithListingKey(c.ctx, hops, start); err == nil {
			answer.HostBoot, answer.HostHome = listed.Boot, listed.Home
			sort.Slice(listed.Keepers, func(i, j int) bool { return listed.Keepers[i].Started < listed.Keepers[j].Started })
			for _, k := range listed.Keepers {
				answer.Kept = append(answer.Kept, keptTerminal(k.Description, k.Program))
			}
			return
		}
	}
	asker := &asker{c: c}
	dialer := c.dialer(start)
	client, release, err := c.pool.Get(c.ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		if l.GetQuiet() {
			return dialer.Dial(ctx, hops, silent{})
		}
		client, err := dialer.Dial(ctx, hops, asker)
		if err == nil {
			c.offerDeviceKey(ctx, asker, client, start, sshc.RouteKey(hops))
		}
		return client, err
	})
	if err != nil {
		answer.Error = openFailure(err)
		return
	}
	defer release()
	hk := c.hostKeeper(client, start, nil)
	if hk.err != nil {
		answer.Error = hk.err.Error()
		return
	}
	listed, err := keeperssh.List(client, hk.program)
	if err != nil {
		answer.Error = err.Error()
		return
	}
	answer.HostBoot = listed.Boot
	answer.HostHome = c.hostFactsOf(client).home
	sort.Slice(listed.Keepers, func(i, j int) bool { return listed.Keepers[i].Started < listed.Keepers[j].Started })
	for _, k := range listed.Keepers {
		answer.Kept = append(answer.Kept, keptTerminal(k.Description, k.Program))
	}
}

// listHere answers with this Mac's own keepers, its local shells, read from their folder as a
// host's are by its keeper program (hostkeeper.ListFolder).
func (c *Core) listHere(answer *cpb.KeptOnHost) {
	c.mu.Lock()
	dir, localErr := c.keepersDir, c.localErr
	c.mu.Unlock()
	if localErr != "" {
		answer.Error = localErr
		return
	}
	listed := ownListed(dir)
	answer.HostBoot = listed.Boot
	if home, err := os.UserHomeDir(); err == nil {
		answer.HostHome = home
	}
	sort.Slice(listed.Keepers, func(i, j int) bool { return listed.Keepers[i].Started < listed.Keepers[j].Started })
	for _, k := range listed.Keepers {
		answer.Kept = append(answer.Kept, keptTerminal(k.Description, k.Program))
	}
}

// checkConnections closes the connections that do not answer at once, then has every terminal
// waiting to connect again try now.
func (c *Core) checkConnections() {
	c.pool.Check(checkTimeout)
	c.mu.Lock()
	for _, rm := range c.remotes {
		if rm.lost.Load() {
			select {
			case rm.kick <- struct{}{}:
			default:
			}
		}
	}
	c.mu.Unlock()
}

// openFailure is what the app shows for a connection that did not open.
func openFailure(err error) string {
	switch {
	case errors.Is(err, sshc.ErrCancelled):
		return "the login was cancelled"
	case errors.Is(err, sshc.ErrNotInFront):
		return sshc.ErrNotInFront.Error()
	}
	return err.Error()
}

// cancelConnect stops terminal id's connecting, if it is connecting; its end is then Closed.
func (c *Core) cancelConnect(id uint64) {
	c.mu.Lock()
	conn := c.connecting[id]
	if conn != nil {
		conn.closed = true
	}
	c.mu.Unlock()
	if conn != nil {
		conn.cancel()
	}
}

// offerDeviceKey asks to put the device key on a host logged in to by password or code alone, and
// puts the listing keys on a host logged in to with a key — neither on the account of a team's host
// someone else shares (SetTeamHosts), whose authorized_keys only its owner changes, in Who May Log
// In… (07-TEAMS.md §1), nor anywhere while this device's own keys are revoked. Revoked keys come
// off at every login first, a team's host's too (takeOffRevoked). route is the connection's
// (sshc.RouteKey).
func (c *Core) offerDeviceKey(ctx context.Context, a *asker, client *sshc.Client, start *cpb.Start, route string) {
	c.goTakeOffRevoked(client, start)
	key := deviceKey(start)
	if key == nil || c.ownRevoked(start) || c.leavesKeys(route, start) {
		return
	}
	if client.Login.SignedWithKey() {
		c.goPutListingKey(client, route, start)
		return
	}
	if !client.Login.TypedOnly() {
		return
	}
	answer, err := a.ask(ctx, client.Hop.Label(), &cpb.Question{Kind: &cpb.Question_InstallKey{
		InstallKey: &cpb.InstallKeyQuestion{Fingerprint: sshc.Fingerprint(key)}}})
	if err != nil || !answer.GetYes() {
		return
	}
	if err := sshc.InstallKey(client, strings.TrimSpace(start.GetDeviceKey()), start.GetRetiredDeviceKeys()); err != nil {
		c.log(cpb.Log_LEVEL_ERROR, err.Error())
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_DeviceKeyInstalled{DeviceKeyInstalled: &cpb.DeviceKeyInstalled{
			TerminalId: a.terminal, Host: client.Hop.Label(), Error: err.Error()}}})
		return
	}
	c.goPutListingKey(client, route, start)
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_DeviceKeyInstalled{DeviceKeyInstalled: &cpb.DeviceKeyInstalled{
		TerminalId: a.terminal, Host: client.Hop.Label()}}})
}

// leavesKeys says whether route logs in to the account of a host of a team someone else shares
// (SetTeamHosts): by its route, as the core logs in, so the same account under another name — a
// saved host of the user's own, an alias of ~/.ssh/config — is left alone too. Each host is routed
// again at each ask, so a change to ~/.ssh/config is followed. Every route is left alone until the
// app has said its teams' hosts whole (SetTeamHosts.complete): a pane restored at launch that
// connects first, or a device that has not yet read its teams from iCloud, must not write to a
// teammate's account for not knowing it is one (a review of 2026-10-26). A device key not offered
// then is offered at the next login; listing keys held back go on when the list is whole.
func (c *Core) leavesKeys(route string, start *cpb.Start) bool {
	c.mu.Lock()
	hosts, known := c.teamHosts, c.teamHostsKnown
	c.mu.Unlock()
	if !known || start == nil {
		return true
	}
	for _, d := range hosts {
		hops, err := sshc.Route(sshc.Destination{Host: d.GetHost(), User: d.GetUser(), Port: int(d.GetPort()),
			Jump: d.GetJump()}, c.routeEnv(start))
		if err == nil && sshc.RouteKey(hops) == route {
			return true
		}
	}
	return false
}

// putListingKeysOnOpen puts the listing keys on every host a key's login is open to, but those whose
// keys are left alone (leavesKeys).
func (c *Core) putListingKeysOnOpen(start *cpb.Start) {
	if start == nil {
		return
	}
	for route, client := range c.pool.Routes() {
		if client.Login.SignedWithKey() && !c.leavesKeys(route, start) {
			c.goPutListingKey(client, route, start)
		}
	}
}

// goPutListingKey puts the listing keys on client's host (putListingKey) in the background, counted
// in listingPuts; not once the core is stopping.
func (c *Core) goPutListingKey(client *sshc.Client, route string, start *cpb.Start) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.stopping {
		return
	}
	c.listingPuts.Add(1)
	go func() {
		defer c.listingPuts.Done()
		c.putListingKey(client, route, start)
	}()
}

// putListingKey puts the listing keys of the user's devices — this one's and the others' synced
// (SetListingKeys) — on client's host, each restricted to listing the keepers (sshc.ListingLine):
// a host the user logs in to with a key, which the user holds there, gets them, and every device
// lists the host with no one asked from then on, though it never logged in there itself (Kennt,
// 2026-10-25: a shell started on the Mac is listed on the iPad). At each key login, and on every
// connection of a key's login open when the set changes (SetListingKeys). Each set of keys once per
// host in a run; a line already there is left; any trouble is logged and tried again at the next.
func (c *Core) putListingKey(client *sshc.Client, route string, start *cpb.Start) {
	// Judged again as it starts, by the teams' hosts as the app last said them: a list that came
	// after this was set off (SetTeamHosts) still keeps it off a teammate's account.
	if c.leavesKeys(route, start) || c.ownRevoked(start) {
		return
	}
	c.mu.Lock()
	lines := append([]string{start.GetListingKey()}, c.listingKeys...)
	revoked := c.revoked
	c.mu.Unlock()
	var keys []string
	seen := map[string]bool{}
	for _, line := range lines {
		line = strings.TrimSpace(line)
		fields := strings.Fields(line)
		// A revoked key goes on no host, whoever's list still holds it.
		if len(fields) < 2 || seen[fields[1]] || slices.Contains(revoked, fields[1]) {
			continue
		}
		if _, _, _, _, err := ssh.ParseAuthorizedKey([]byte(line)); err != nil {
			continue
		}
		seen[fields[1]] = true
		keys = append(keys, line)
	}
	if len(keys) == 0 {
		return
	}
	host := client.Hop.Label()
	set := strings.Join(keys, "\n")
	c.mu.Lock()
	done := c.listingPut[host] == set
	c.listingPut[host] = set
	c.mu.Unlock()
	if done {
		return
	}
	for _, key := range keys {
		if err := sshc.InstallKey(client, sshc.ListingLine(key), nil); err != nil {
			c.mu.Lock()
			delete(c.listingPut, host)
			c.mu.Unlock()
			c.log(cpb.Log_LEVEL_ERROR, "putting the listing keys on "+host+": "+err.Error())
			return
		}
	}
	c.mu.Lock()
	delete(c.listingRefused, host)
	c.mu.Unlock()
}

// ownRevoked says whether one of this device's own keys, its device key or its listing key, is
// revoked (SetRevokedKeys): the device was taken off the user's hosts, and puts no key on any.
func (c *Core) ownRevoked(start *cpb.Start) bool {
	c.mu.Lock()
	revoked := c.revoked
	c.mu.Unlock()
	for _, key := range []ssh.PublicKey{deviceKey(start), listingKey(start)} {
		if key != nil && slices.Contains(revoked, base64.StdEncoding.EncodeToString(key.Marshal())) {
			return true
		}
	}
	return false
}

// takeOffRevoked takes the revoked keys (SetRevokedKeys) off client's host: every line of the
// login's authorized_keys holding one, whatever its comment (sshc.RemoveKeys). A lost device's keys
// thus come off the hosts that were off or failed when the user took it off them, and the hosts
// added since, at the next login of any of the user's devices (a review of 2026-10-27). On a team's
// host someone else shares too, unlike the keys put on (leavesKeys): taking a key off lets no one
// in. Each set once per host in a run; trouble is logged and tried again at the next login.
func (c *Core) takeOffRevoked(client *sshc.Client) {
	host := client.Hop.Label()
	c.mu.Lock()
	revoked := c.revoked
	set := strings.Join(revoked, "\n")
	done := len(revoked) == 0 || c.revokedDone[host] == set
	c.revokedDone[host] = set
	c.mu.Unlock()
	if done {
		return
	}
	n, err := sshc.RemoveKeys(client, revoked, nil)
	if err != nil {
		c.mu.Lock()
		delete(c.revokedDone, host)
		c.mu.Unlock()
		c.log(cpb.Log_LEVEL_ERROR, "taking revoked keys off "+host+": "+err.Error())
		return
	}
	if n > 0 {
		c.log(cpb.Log_LEVEL_INFO, fmt.Sprintf("took %d line(s) of revoked keys off %s", n, host))
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_RevokedTakenOff{RevokedTakenOff: &cpb.RevokedTakenOff{
			Host: host, Removed: uint32(n)}}})
	}
}

// goTakeOffRevoked takes the revoked keys off client's host (takeOffRevoked) in the background,
// counted in listingPuts; not once the core is stopping, nor before it started.
func (c *Core) goTakeOffRevoked(client *sshc.Client, start *cpb.Start) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.stopping || start == nil || len(c.revoked) == 0 {
		return
	}
	c.listingPuts.Add(1)
	go func() {
		defer c.listingPuts.Done()
		c.takeOffRevoked(client)
	}()
}

// takeOffRevokedOnOpen takes the revoked keys off every host a login is open to, a team's too.
func (c *Core) takeOffRevokedOnOpen(start *cpb.Start) {
	for _, client := range c.pool.Routes() {
		c.goTakeOffRevoked(client, start)
	}
}

// listingKey is Start's listing key, or nil.
func listingKey(start *cpb.Start) ssh.PublicKey {
	if start.GetListingKey() == "" {
		return nil
	}
	key, _, _, _, err := ssh.ParseAuthorizedKey([]byte(start.GetListingKey()))
	if err != nil {
		return nil
	}
	return key
}

// listWithListingKey lists the keepers on the host hops lead to, logging in to it with only the
// listing key; a host that turns the key down is not tried again in this run until the key is put
// there (putListingKey): a login refused every half minute is what fail2ban bans an address for.
func (c *Core) listWithListingKey(ctx context.Context, hops []sshc.Hop, start *cpb.Start) (hostkeeper.ListAnswer, error) {
	key := listingKey(start)
	if key == nil {
		return hostkeeper.ListAnswer{}, errors.New("no listing key")
	}
	host := hops[len(hops)-1].Label()
	c.mu.Lock()
	refused := c.listingRefused[host]
	c.mu.Unlock()
	if refused {
		return hostkeeper.ListAnswer{}, errors.New(host + " turned the listing key down")
	}
	a := &asker{c: c}
	client, err := c.dialer(start).DialListing(ctx, hops, silent{}, key, func(data []byte) ([]byte, error) {
		answer, err := a.ask(ctx, host, &cpb.Question{Kind: &cpb.Question_Sign{Sign: &cpb.SignQuestion{Data: data,
			Listing: true}}})
		if err != nil {
			return nil, err
		}
		return answer.GetSignature(), nil
	})
	if err != nil {
		var auth *sshc.LoginRefusedError
		if errors.As(err, &auth) {
			c.mu.Lock()
			c.listingRefused[host] = true
			c.mu.Unlock()
		}
		return hostkeeper.ListAnswer{}, err
	}
	defer client.Close()
	out, err := sshc.RunListing(client)
	if err != nil {
		return hostkeeper.ListAnswer{}, err
	}
	return keeperssh.ParseList(out)
}

// deviceKey is Start's device key, or nil.
func deviceKey(start *cpb.Start) ssh.PublicKey {
	if start.GetDeviceKey() == "" {
		return nil
	}
	key, _, _, _, err := ssh.ParseAuthorizedKey([]byte(start.GetDeviceKey()))
	if err != nil {
		return nil
	}
	return key
}

func (c *Core) dialer(start *cpb.Start) *sshc.Dialer {
	d := &sshc.Dialer{KnownHosts: c.knownHosts(start), Keys: sshc.Keys{Device: deviceKey(start)}}
	if name, v := start.GetAppName(), start.GetAppVersion(); name != "" {
		d.ClientVersion = "SSH-2.0-" + name
		if v != "" {
			d.ClientVersion += "_" + strings.ReplaceAll(v, " ", "")
		}
	}
	return d
}

// knownHosts is the one KnownHosts for start's file, so its writes take one lock; each change to
// it is sent to the app (TrustedHostKeys).
func (c *Core) knownHosts(start *cpb.Start) *sshc.KnownHosts {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.hostKeys == nil || c.hostKeys.Own != start.GetKnownHosts() {
		kh := &sshc.KnownHosts{Own: start.GetKnownHosts()}
		kh.OnChange = func() { c.sendTrustedKeys(kh, 0) }
		c.hostKeys = kh
	}
	return c.hostKeys
}

// sendTrustedKeys sends every key of kh's file (TrustedHostKeys), answering request (0: none).
// keysMu keeps the lists going out in the order they were read, so a later one never shows the file
// older than an earlier one did — a connection's trusted key and an answer can be sent at once.
func (c *Core) sendTrustedKeys(kh *sshc.KnownHosts, request uint64) {
	c.keysMu.Lock()
	defer c.keysMu.Unlock()
	trusted, err := kh.Trusted()
	if err != nil {
		// Sending a part would read, to the app, as the rest forgotten.
		c.log(cpb.Log_LEVEL_ERROR, "reading the trusted host keys: "+err.Error())
		return
	}
	msg := &cpb.TrustedHostKeys{RequestId: request}
	for _, t := range trusted {
		msg.Keys = append(msg.Keys, &cpb.TrustedHostKey{Host: t.Host, Key: authorizedKey(t.Key)})
	}
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_TrustedHostKeys{TrustedHostKeys: msg}})
}

// authorizedKey writes key as authorized_keys does, without a comment or newline.
func authorizedKey(key ssh.PublicKey) string {
	return strings.TrimSuffix(string(ssh.MarshalAuthorizedKey(key)), "\n")
}

// onTrustHostKeys adds the keys another device trusted to sdTerm's file, and answers with them all.
func (c *Core) onTrustHostKeys(t *cpb.TrustHostKeys) {
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		return
	}
	var keys []sshc.TrustedKey
	for _, k := range t.GetKeys() {
		key, _, _, _, err := ssh.ParseAuthorizedKey([]byte(k.GetKey()))
		if err != nil || k.GetHost() == "" {
			c.log(cpb.Log_LEVEL_ERROR, "a host key to trust could not be read, for "+k.GetHost())
			continue
		}
		keys = append(keys, sshc.TrustedKey{Host: k.GetHost(), Key: key})
	}
	kh := c.knownHosts(start)
	if err := kh.Trust(keys); err != nil {
		c.log(cpb.Log_LEVEL_ERROR, "trusting host keys: "+err.Error())
	}
	c.sendTrustedKeys(kh, t.GetRequestId())
}

// routeEnv is what a route is resolved with: the book and keys of Start.ssh_dir, the app's
// environment.
func (c *Core) routeEnv(start *cpb.Start) sshc.Env {
	env := sshc.Env{SSHDir: start.GetSshDir(), Getenv: c.getenv, LocalUser: c.getenv("USER")}
	if env.LocalUser == "" {
		if u, err := user.Current(); err == nil {
			env.LocalUser = u.Username
		}
	}
	env.Home, _ = os.UserHomeDir()
	if env.SSHDir != "" {
		env.Home = filepath.Dir(env.SSHDir)
		if book, err := sshconfig.Load(filepath.Join(env.SSHDir, "config"), env.Home); err == nil {
			env.Book = book
		} else {
			c.log(cpb.Log_LEVEL_ERROR, "~/.ssh/config: "+err.Error())
		}
	}
	return env
}

// getenv reads the app's environment as the core took it.
func (c *Core) getenv(key string) string {
	for i := len(c.environment) - 1; i >= 0; i-- {
		if k, v, ok := strings.Cut(c.environment[i], "="); ok && k == key {
			return v
		}
	}
	return ""
}

// onListHosts reads the host book — ~/.ssh/config, or the file the app names to import hosts from
// (06-SYNC.md §2) — and sends it, naming the request.
func (c *Core) onListHosts(l *cpb.ListHosts) {
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	hosts := &cpb.Hosts{RequestId: l.GetRequestId()}
	var list []sshconfig.Host
	var err error
	if l.GetPath() != "" {
		list, err = sshconfig.ReadFile(l.GetPath())
	} else if dir := start.GetSshDir(); dir != "" {
		list, err = sshconfig.Read(filepath.Join(dir, "config"), filepath.Dir(dir))
	}
	if err != nil {
		hosts.Error = err.Error()
	}
	for _, h := range list {
		hosts.Hosts = append(hosts.Hosts, &cpb.ConfigHost{Alias: h.Alias, Aliases: h.Aliases, User: h.User,
			HostName: h.HostName, Port: h.Port, ProxyJump: h.ProxyJump, MayDiffer: h.MayDiffer})
	}
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Hosts{Hosts: hosts}})
}

// onForgetHostKey forgets a key sdTerm trusts for a host, or all of them, and answers with the
// keys left.
func (c *Core) onForgetHostKey(f *cpb.ForgetHostKey) {
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		return
	}
	kh := c.knownHosts(start)
	// Answered whatever happens, so the app does not wait for its request.
	defer c.sendTrustedKeys(kh, f.GetRequestId())
	var key ssh.PublicKey
	if f.GetKey() != "" {
		k, _, _, _, err := ssh.ParseAuthorizedKey([]byte(f.GetKey()))
		if err != nil {
			c.log(cpb.Log_LEVEL_ERROR, "a host key to forget could not be read, for "+f.GetHost())
			return
		}
		key = k
	}
	if err := kh.Forget(f.GetHost(), key); err != nil {
		c.log(cpb.Log_LEVEL_ERROR, "forgetting the key of "+f.GetHost()+": "+err.Error())
	}
}

// onAnswer hands an answer to the connection that asked.
func (c *Core) onAnswer(a *cpb.Answer) {
	c.mu.Lock()
	ch := c.questions[a.GetId()]
	delete(c.questions, a.GetId())
	c.mu.Unlock()
	if ch != nil {
		ch <- a // buffered: the asker may have stopped waiting
	}
}

// asker asks the app what one terminal's connection needs (sshc.Prompter), and tells it how the
// connection goes (sshc.Tracer, ConnectProgress) — for a terminal; an asker of no terminal (a list,
// removing a keeper) tells nothing.
type asker struct {
	c        *Core
	terminal uint64

	mu    sync.Mutex
	began time.Time
	stage cpb.ConnectProgress_Stage
	sent  bool
}

// newAsker is the asker of one attempt at connecting terminal id: its log begins now.
func newAsker(c *Core, id uint64) *asker {
	return &asker{c: c, terminal: id, began: time.Now()}
}

// Trace tells the app a line of the connection (sshc.Tracer).
func (a *asker) Trace(stage sshc.Stage, line string) {
	switch stage {
	case sshc.StageReaching:
		a.progress(cpb.ConnectProgress_STAGE_REACHING, line)
	case sshc.StageHostKey:
		a.progress(cpb.ConnectProgress_STAGE_HOST_KEY, line)
	case sshc.StageLogin:
		a.progress(cpb.ConnectProgress_STAGE_LOGIN, line)
	default:
		a.progress(cpb.ConnectProgress_STAGE_UNSPECIFIED, line)
	}
}

// progress tells the app a line of the attempt, in stage; STAGE_UNSPECIFIED keeps the stage it is in.
func (a *asker) progress(stage cpb.ConnectProgress_Stage, line string) {
	if a == nil || a.terminal == 0 {
		return
	}
	a.mu.Lock()
	if stage == cpb.ConnectProgress_STAGE_UNSPECIFIED {
		stage = a.stage
	}
	if stage == cpb.ConnectProgress_STAGE_UNSPECIFIED {
		stage = cpb.ConnectProgress_STAGE_REACHING
	}
	a.stage = stage
	first := !a.sent
	a.sent = true
	elapsed := time.Since(a.began).Milliseconds()
	a.mu.Unlock()
	a.c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_ConnectProgress{ConnectProgress: &cpb.ConnectProgress{
		TerminalId: a.terminal, Stage: stage, Line: line, ElapsedMs: uint32(min(elapsed, 1<<31)), First: first}}})
}

// shell tells the app a line of starting the shell (STAGE_SHELL).
func (a *asker) shell(format string, args ...any) {
	a.progress(cpb.ConnectProgress_STAGE_SHELL, fmt.Sprintf(format, args...))
}

// failed tells the app the attempt's last line: why it failed. A connecting stopped by the user
// (the pane closed, Cancel) says nothing more.
func (a *asker) failed(err error) {
	if errors.Is(err, context.Canceled) {
		return
	}
	a.progress(cpb.ConnectProgress_STAGE_UNSPECIFIED, "Could not connect: "+openFailure(err))
}

// ask sends q and waits for its answer; when ctx ends first, the question is withdrawn.
func (a *asker) ask(ctx context.Context, host string, q *cpb.Question) (*cpb.Answer, error) {
	c := a.c
	ch := make(chan *cpb.Answer, 1)
	c.mu.Lock()
	c.nextQuestion++
	q.Id, q.TerminalId, q.Host = c.nextQuestion, a.terminal, host
	c.questions[q.Id] = ch
	c.mu.Unlock()
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Question{Question: q}})
	select {
	case answer := <-ch:
		switch {
		case answer.GetCancel():
			return nil, sshc.ErrCancelled
		case answer.GetNotInFront():
			return nil, sshc.ErrNotInFront
		}
		return answer, nil
	case <-ctx.Done():
		c.mu.Lock()
		delete(c.questions, q.Id)
		c.mu.Unlock()
		c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_QuestionWithdrawn{QuestionWithdrawn: &cpb.QuestionWithdrawn{Id: q.Id}}})
		return nil, ctx.Err()
	}
}

func (a *asker) TrustHostKey(ctx context.Context, q sshc.KeyQuestion) (bool, error) {
	answer, err := a.ask(ctx, q.Host, &cpb.Question{Kind: &cpb.Question_HostKey{HostKey: &cpb.HostKeyQuestion{
		Algorithm: q.Key.Type(), Fingerprint: sshc.Fingerprint(q.Key), KnownAs: q.KnownAs}}})
	if err != nil {
		return false, err
	}
	return answer.GetYes(), nil
}

func (a *asker) Secret(ctx context.Context, host string, s sshc.Secret) (string, error) {
	kind := map[sshc.SecretKind]cpb.SecretQuestion_Kind{sshc.SecretPassword: cpb.SecretQuestion_KIND_PASSWORD,
		sshc.SecretPassphrase: cpb.SecretQuestion_KIND_PASSPHRASE, sshc.SecretPrompt: cpb.SecretQuestion_KIND_PROMPT}[s.Kind]
	answer, err := a.ask(ctx, host, &cpb.Question{Kind: &cpb.Question_Secret{Secret: &cpb.SecretQuestion{Kind: kind,
		Prompt: s.Prompt, Echo: s.Echo, Name: s.Name, Instruction: s.Instruction}}})
	if err != nil {
		return "", err
	}
	return answer.GetText(), nil
}

func (a *asker) SignWithDeviceKey(ctx context.Context, host string, data []byte) ([]byte, error) {
	answer, err := a.ask(ctx, host, &cpb.Question{Kind: &cpb.Question_Sign{Sign: &cpb.SignQuestion{Data: data}}})
	if err != nil {
		return nil, err
	}
	return answer.GetSignature(), nil
}

func (a *asker) SignForwarded(ctx context.Context, host string, data []byte, purpose string) ([]byte, error) {
	answer, err := a.ask(ctx, host, &cpb.Question{Kind: &cpb.Question_Sign{Sign: &cpb.SignQuestion{Data: data,
		Forwarded: true, Purpose: purpose}}})
	if err != nil {
		return nil, err
	}
	return answer.GetSignature(), nil
}

// hostFactsRead is a connection's hostFacts, read once.
type hostFactsRead struct {
	once  sync.Once
	facts hostFacts
}

// hostFacts is what a host says of itself once per connection (hostFactsOf).
type hostFacts struct {
	// name is `uname -n`; system is `uname -s` ("Linux", "Darwin"); home is the login's $HOME;
	// platform is the kind of machine beyond its system (platformProbe), "" when none is recognised;
	// os is its operating system ("ubuntu", "synology", "macos"…), "" when the probe did not run;
	// machine is a digest of its machine id (machineDigest), "" when it has none the probe could read.
	// user is the user the connection logged in as.
	name, system, home, platform, os, machine, user string
}

// machineDigest names a machine by its id (/etc/machine-id, a Mac's IOPlatformUUID) without giving
// the id away, as machine-id(5) asks of an app: a hash of it under sdTerm's own prefix.
func machineDigest(id string) string {
	id = strings.TrimSpace(id)
	if id == "" {
		return ""
	}
	sum := sha256.Sum256([]byte("sdTerm machine " + id))
	return hex.EncodeToString(sum[:16])
}

// thisMachine is this Mac as hosts are named (machineDigest of its IOPlatformUUID), for Ready; empty
// where it cannot be read.
func thisMachine() string {
	out, err := exec.Command("/usr/sbin/ioreg", "-rd1", "-c", "IOPlatformExpertDevice").Output()
	if err != nil {
		return ""
	}
	for _, line := range strings.Split(string(out), "\n") {
		if _, value, ok := strings.Cut(line, `"IOPlatformUUID" = "`); ok {
			return machineDigest(strings.TrimSuffix(strings.TrimSpace(value), `"`))
		}
	}
	return ""
}

// platformProbe prints two lines: which of the app's host kinds the host is beyond its system, by
// what such a machine carries — a container's marker file, a NAS system's config, a router system's
// release file, a Raspberry Pi's board model, an NVIDIA device, a cloud's firmware vendor — or an
// empty line; then its operating system, for its logo in the app: a NAS or hypervisor system by its
// own files, else /etc/os-release's ID ("ubuntu", "debian"…), "linux" without one, "macos", or
// `uname -s` lowercased ("freebsd"). The second line is never empty, so a missing one says the
// probe did not run. A third line is the machine's id — /etc/machine-id, D-Bus's, or a Mac's
// IOPlatformUUID, by its full path, as a login's PATH may leave /usr/sbin out — empty when it has
// none, so one machine reached by two addresses is seen as one (2026-10-25). It runs in sh (sh -c '…', no single quote inside), whatever the login's
// shell, and ends with printf, so it succeeds when nothing matches. The first line's words are
// HostKind's raw values in the app. Found 2026-10-24: a Synology NAS said only "Linux", and its
// tile said L.
const platformProbe = `sh -c 'p=
if [ -f /.dockerenv ] || [ -f /run/.containerenv ]; then p=container
elif [ -f /etc/synoinfo.conf ] || [ -f /etc.defaults/synoinfo.conf ] || [ -f /etc/config/qpkg.conf ] ||
  [ -f /etc/unraid-version ] || [ -d /etc/openmediavault ] || grep -qi truenas /etc/version 2>/dev/null; then p=nas
elif [ -f /etc/openwrt_release ] || [ -d /opt/vyatta ] || [ -f /etc/platform ] || [ -d /usr/local/opnsense ]; then p=router
elif grep -qi raspberry /proc/device-tree/model 2>/dev/null; then p=raspberryPi
elif [ -e /dev/nvidia0 ] || command -v nvidia-smi >/dev/null 2>&1; then p=gpu
elif grep -qiE "amazon|google|digitalocean|hetzner|linode|akamai|vultr|oracle|scaleway|ovh" \
  /sys/class/dmi/id/sys_vendor /sys/class/dmi/id/bios_vendor 2>/dev/null; then p=cloud
fi
s=$(uname -s 2>/dev/null)
if [ "$s" = Darwin ]; then o=macos
elif [ -f /etc/synoinfo.conf ] || [ -f /etc.defaults/synoinfo.conf ]; then o=synology
elif [ -f /etc/config/qpkg.conf ]; then o=qnap
elif [ -f /etc/unraid-version ]; then o=unraid
elif grep -qi truenas /etc/version 2>/dev/null; then o=truenas
elif [ -d /etc/openmediavault ]; then o=openmediavault
elif [ -d /etc/pve ]; then o=proxmox
elif [ -f /etc/os-release ]; then o=$(sed -n "s/^ID=//p" /etc/os-release | tr -d "\"[:space:]")
elif [ "$s" = Linux ]; then o=linux
else o=$(printf "%s" "$s" | tr "[:upper:]" "[:lower:]")
fi
m=$(cat /etc/machine-id 2>/dev/null || cat /var/lib/dbus/machine-id 2>/dev/null)
if [ -z "$m" ] && [ "$s" = Darwin ]; then
  m=$(/usr/sbin/ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | sed -n "s/.*\"IOPlatformUUID\" = \"\(.*\)\"/\1/p")
fi
printf "%s\n%s\n%s\n" "$p" "${o:-linux}" "$m"'`

// hostFactsOf is what client's host says of itself, read once per connection. Its name (`uname -n`,
// which is what the shells' integration reports in OSC 7: bash's $HOSTNAME, zsh's $HOST, fish's
// $hostname) lets its terminals' emulators tell the host's own folders from those of a host reached
// from it (termhost.Config.Hostname). Its system (`uname -s`) names the host's kind in the app. Its
// home folder lets the app write the host's folders from ~, as the host's own shells do: the app's
// own home is another machine's (an iPad's is its app container), so without it every folder on a
// host was shown whole (2026-10-23). Without the name, every folder a shell on the host reported
// was another machine's, and its prompts carried none, so no path printed there was ever looked up
// (2026-10-23). Its platform tells a NAS, a router, a container… from any other machine of its
// system, for its kind in the app. A fact that cannot be read is empty: then folders count as another host's and are
// shown whole, as before.
func (c *Core) hostFactsOf(client *sshc.Client) hostFacts {
	c.mu.Lock()
	hn := c.hostNames[client]
	if hn == nil {
		hn = &hostFactsRead{}
		c.hostNames[client] = hn
		go func() {
			<-client.Done()
			c.mu.Lock()
			delete(c.hostNames, client)
			c.mu.Unlock()
		}()
	}
	c.mu.Unlock()
	hn.once.Do(func() {
		hn.facts.user = client.Hop.User
		s, err := client.NewSession()
		if err != nil {
			return
		}
		defer s.Close()
		// One line each, so a name with spaces in it is still read whole. printf and $HOME are
		// the same in sh, bash, zsh, fish and csh, whichever is the login's shell.
		out, err := s.Output(`uname -s; uname -n; printf '%s\n' "$HOME"`)
		if err != nil {
			return
		}
		lines := strings.Split(strings.TrimRight(string(out), "\n"), "\n")
		if len(lines) >= 2 {
			hn.facts.system, hn.facts.name = strings.TrimSpace(lines[0]), strings.TrimSpace(lines[1])
		}
		if len(lines) >= 3 && strings.HasPrefix(lines[2], "/") {
			hn.facts.home = strings.TrimRight(lines[2], "/")
		}
		// On a session of its own, so a host where it fails still gives the facts above.
		if p, err := client.NewSession(); err == nil {
			defer p.Close()
			if out, err := p.Output(platformProbe); err == nil {
				if lines := strings.Split(strings.TrimRight(string(out), "\n"), "\n"); len(lines) == 2 || len(lines) == 3 {
					hn.facts.platform, hn.facts.os = strings.TrimSpace(lines[0]), strings.TrimSpace(lines[1])
					if len(lines) == 3 {
						hn.facts.machine = machineDigest(lines[2])
					}
				}
			}
		}
	})
	return hn.facts
}
