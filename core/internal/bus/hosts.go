// hosts.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-10-23
//
// Purpose: terminals on hosts (Docs/DESIGN.md §5.2): OpenHost connects over SSH (core/internal/sshc)
// and runs the host's shell as the terminal's link; what the connection needs from the user — a
// host key to trust, a password, a passphrase, a code, the device key's signature, putting the
// device key on the host — goes to the app as a Question and waits for its Answer (§4.2); and the
// host book, read from ~/.ssh/config.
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
// - Nothing typed is kept: an answer goes to the goroutine that asked and is dropped.

//go:build unix

package bus

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/user"
	"path/filepath"
	"strings"

	"golang.org/x/crypto/ssh"

	cpb "github.com/kennss/sdTerm/core/gen/sdterm/core/v1"
	"github.com/kennss/sdTerm/core/internal/sshc"
	"github.com/kennss/sdTerm/core/internal/sshconfig"
	pb "github.com/kennss/sdTerm/engine/gen/terminal/v1"
	"github.com/kennss/sdTerm/engine/termhost"
)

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
	c.mu.Lock()
	start := c.start
	reused := id == 0 || c.usedIDs[id]
	var conn *connecting
	if !reused {
		c.usedIDs[id] = true
		c.opening[id] = nil
		ctx, cancel := context.WithCancel(c.ctx)
		conn = &connecting{cancel: cancel}
		c.connecting[id] = conn
		go c.connect(ctx, id, conn, start, open, o.GetDestination())
	}
	c.mu.Unlock()
	if reused {
		c.log(cpb.Log_LEVEL_ERROR, fmt.Sprintf("terminal id %d is zero or was used before", id))
	}
}

func (c *Core) connect(ctx context.Context, id uint64, conn *connecting, start *cpb.Start, open *pb.TerminalOpen,
	d *cpb.Destination) {
	defer conn.cancel()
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
	asker := &asker{c: c, terminal: id}
	dialer := c.dialer(start)
	client, release, err := c.pool.Get(ctx, sshc.RouteKey(hops), func(ctx context.Context) (*sshc.Client, error) {
		client, err := dialer.Dial(ctx, hops, asker)
		if err == nil {
			c.offerDeviceKey(ctx, asker, client, start)
		}
		return client, err
	})
	if err != nil {
		var changed *sshc.HostKeyChangedError
		if errors.As(err, &changed) {
			c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_HostKeyChanged{HostKeyChanged: &cpb.HostKeyChanged{
				TerminalId: id, Host: changed.Host, Algorithm: changed.Key.Type(),
				Fingerprint: sshc.Fingerprint(changed.Key), TrustedFingerprint: sshc.Fingerprint(changed.Trusted)}}})
		}
		finish(err)
		return
	}
	cols, rows := int(open.GetColumns()), int(open.GetRows())
	if cols <= 0 || rows <= 0 {
		cols, rows = 80, 24
	}
	env := map[string]string{"LANG": pickLocale(start.GetPreferredLanguages()), "COLORTERM": "truecolor",
		"TERM_PROGRAM": start.GetAppName()}
	if v := start.GetAppVersion(); v != "" {
		env["TERM_PROGRAM_VERSION"] = v
	}
	shell, err := sshc.OpenShell(client, release, sshc.ShellOptions{Columns: cols, Rows: rows, Env: env,
		ForwardAgent: hops[len(hops)-1].ForwardAgent})
	if err != nil {
		finish(err)
		return
	}
	if ctx.Err() != nil { // closed while the shell started
		shell.Close()
		finish(ctx.Err())
		return
	}
	c.attach(id, "", shell, termhost.LinkInfo{Columns: cols, Rows: rows}, triggers, "")
	finish(nil)
}

// openFailure is what the app shows for a connection that did not open.
func openFailure(err error) string {
	if errors.Is(err, sshc.ErrCancelled) {
		return "Not connected: cancelled."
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

// offerDeviceKey asks to put the device key on a host logged in to by password or code alone.
func (c *Core) offerDeviceKey(ctx context.Context, a *asker, client *sshc.Client, start *cpb.Start) {
	key := deviceKey(start)
	if key == nil || !client.Login.TypedOnly() {
		return
	}
	answer, err := a.ask(ctx, client.Hop.Label(), &cpb.Question{Kind: &cpb.Question_InstallKey{
		InstallKey: &cpb.InstallKeyQuestion{Fingerprint: sshc.Fingerprint(key)}}})
	if err != nil || !answer.GetYes() {
		return
	}
	if err := sshc.InstallKey(client, strings.TrimSpace(start.GetDeviceKey()), start.GetRetiredDeviceKeys()); err != nil {
		c.log(cpb.Log_LEVEL_ERROR, err.Error())
	}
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

// knownHosts is the one KnownHosts for start's file, so its writes take one lock.
func (c *Core) knownHosts(start *cpb.Start) *sshc.KnownHosts {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.hostKeys == nil || c.hostKeys.Own != start.GetKnownHosts() {
		c.hostKeys = &sshc.KnownHosts{Own: start.GetKnownHosts()}
	}
	return c.hostKeys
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

// onListHosts reads the host book and sends it.
func (c *Core) onListHosts() {
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	hosts := &cpb.Hosts{}
	if dir := start.GetSshDir(); dir != "" {
		list, err := sshconfig.Read(filepath.Join(dir, "config"), filepath.Dir(dir))
		if err != nil {
			hosts.Error = err.Error()
		}
		for _, h := range list {
			hosts.Hosts = append(hosts.Hosts, &cpb.ConfigHost{Alias: h.Alias, Aliases: h.Aliases, User: h.User,
				HostName: h.HostName, Port: h.Port, MayDiffer: h.MayDiffer})
		}
	}
	c.send(&cpb.CoreToApp{Kind: &cpb.CoreToApp_Hosts{Hosts: hosts}})
}

// onForgetHostKey forgets the keys sdTerm trusts for a host.
func (c *Core) onForgetHostKey(f *cpb.ForgetHostKey) {
	c.mu.Lock()
	start := c.start
	c.mu.Unlock()
	if start == nil {
		return
	}
	if err := c.knownHosts(start).Forget(f.GetHost()); err != nil {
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

// asker asks the app what one terminal's connection needs (sshc.Prompter).
type asker struct {
	c        *Core
	terminal uint64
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
		if answer.GetCancel() {
			return nil, sshc.ErrCancelled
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

func (a *asker) TrustHostKey(ctx context.Context, host string, key ssh.PublicKey) (bool, error) {
	answer, err := a.ask(ctx, host, &cpb.Question{Kind: &cpb.Question_HostKey{HostKey: &cpb.HostKeyQuestion{
		Algorithm: key.Type(), Fingerprint: sshc.Fingerprint(key)}}})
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
