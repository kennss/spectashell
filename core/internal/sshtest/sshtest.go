// sshtest.go
// Author: Kennt Kim
// Created: 2026-10-23 · Last updated: 2026-11-01
//
// Purpose: an SSH server in the test process (x/crypto's server side) for tests of the SSH client
// (sshc) and of the core's terminals on hosts (bus) to connect to: host keys of the test's choosing, logins by key, password, keyboard-interactive code,
// a key and then a code (partial success), or none; shells on real pseudo-terminals with their size
// and environment recorded; commands (exec) run by sh with a home of the test's; SFTP when asked
// (pkg/sftp's server, from the home); direct-tcpip, for a jump through it; and agent forwarding,
// whose forwarded agent the test reaches as a program on the host would (Agent), and which, as
// sshd, a session's shell and commands reach through the socket SSH_AUTH_SOCK names.
// A key put in the home's authorized_keys with `command="…"` runs that command whatever the client
// asks, and with `restrict` gets no terminal, as OpenSSH's sshd does (the listing key, sshc).
//
// Notes:
// - For tests, and for the website's recordings (cmd/sitehost, which serves it with Serve and a
//   shell of its own): it runs what it is asked on this machine, with no sandbox.

//go:build unix

package sshtest

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"strings"
	"sync"
	"syscall"
	"testing"

	"github.com/creack/pty"
	"github.com/pkg/sftp"
	"golang.org/x/crypto/ssh"
	"golang.org/x/crypto/ssh/agent"
)

// Server is what the test sets and what it records.
type Server struct {
	Addr string
	// What it takes.
	HostKeys    []ssh.Signer
	Keys        []ssh.PublicKey // authorized keys
	Password    string
	Code        string // keyboard-interactive's answer
	KeyThenCode bool   // a key, then the code (two factors)
	None        bool   // no login at all
	Jumps       bool   // direct-tcpip allowed
	SFTP        bool   // the sftp subsystem served
	Home        string
	// JumpTo, when set, says which direct-tcpip targets are allowed (host as the client named it); the rest are
	// refused as prohibited.
	JumpTo func(host string, port uint32) bool
	// SFTPHandlers, when set, serve the sftp subsystem through pkg/sftp's request server, starting at Home, instead
	// of the file system as it is (sitehost's fenced view).
	SFTPHandlers *sftp.Handlers
	// Shell is the program a shell request starts; /bin/sh when empty.
	Shell string
	// Env is added to what shells and commands start with (PATH, SPECTASHELL_RUNTIME_DIR).
	Env []string

	mu sync.Mutex
	// forwarded is the connection whose shell asked for the agent (auth-agent-req@openssh.com).
	forwarded *ssh.ServerConn
	logins    int
	env       map[string]string
	size      [2]int // the last pty size: columns, rows
	conns     []net.Conn
}

// Agent is the agent forwarded to this server, as a program on the host reaches it: a channel to
// the client (auth-agent@openssh.com). It fails while no shell asked for one.
func (s *Server) Agent() (agent.ExtendedAgent, io.Closer, error) {
	s.mu.Lock()
	conn := s.forwarded
	s.mu.Unlock()
	if conn == nil {
		return nil, nil, errors.New("no agent was forwarded")
	}
	ch, reqs, err := conn.OpenChannel("auth-agent@openssh.com", nil)
	if err != nil {
		return nil, nil, err
	}
	go ssh.DiscardRequests(reqs)
	return agent.NewClient(ch), ch, nil
}

// agentSocket listens on a socket of its own, as sshd does for a session that forwards the agent,
// and carries each connection to it through a channel to the client (auth-agent@openssh.com). stop
// closes it and removes its folder, as the session ends.
func agentSocket(conn *ssh.ServerConn) (path string, stop func(), err error) {
	dir, err := os.MkdirTemp("/tmp", "sa")
	if err != nil {
		return "", nil, err
	}
	path = dir + "/agent.sock"
	ln, err := net.Listen("unix", path)
	if err != nil {
		os.RemoveAll(dir)
		return "", nil, err
	}
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			ch, reqs, err := conn.OpenChannel("auth-agent@openssh.com", nil)
			if err != nil {
				c.Close()
				continue
			}
			go ssh.DiscardRequests(reqs)
			go func() { io.Copy(ch, c); ch.CloseWrite() }()
			go func() { io.Copy(c, ch); c.Close() }()
		}
	}()
	return path, func() { ln.Close(); os.RemoveAll(dir) }, nil
}

// NewHostKey is a new Ed25519 host key.
func NewHostKey(t testing.TB) ssh.Signer {
	t.Helper()
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	s, err := ssh.NewSignerFromKey(priv)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

// Serve answers on ln until it is closed, outside a test: HostKeys and Home must be set; Addr is
// left as the caller set it.
func (s *Server) Serve(ln net.Listener) {
	s.mu.Lock()
	if s.env == nil {
		s.env = map[string]string{}
	}
	s.mu.Unlock()
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		s.mu.Lock()
		s.conns = append(s.conns, c)
		s.mu.Unlock()
		go s.serve(c)
	}
}

// Start listens on 127.0.0.1; the server ends with the test.
func (s *Server) Start(t testing.TB) *Server {
	t.Helper()
	if len(s.HostKeys) == 0 {
		s.HostKeys = []ssh.Signer{NewHostKey(t)}
	}
	if s.Home == "" {
		s.Home = t.TempDir()
	}
	s.env = map[string]string{}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	s.Addr = ln.Addr().String()
	t.Cleanup(func() {
		ln.Close()
		s.DropAll()
	})
	go s.Serve(ln)
	return s
}

// DropAll cuts every connection, as a network that went away.
func (s *Server) DropAll() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, c := range s.conns {
		c.Close()
	}
	s.conns = nil
}

// SetHostKeys changes the keys the server presents, as a reinstalled host does.
func (s *Server) SetHostKeys(keys ...ssh.Signer) {
	s.mu.Lock()
	s.HostKeys = keys
	s.mu.Unlock()
}

// LoginCount is how many connections logged in.
func (s *Server) LoginCount() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.logins
}

// Port is the port it listens on.
func (s *Server) Port() int {
	_, p, _ := net.SplitHostPort(s.Addr)
	var n int
	fmt.Sscan(p, &n)
	return n
}

// authorized says whether key may log in, and with which of its authorized_keys line's options.
func (s *Server) authorized(key ssh.PublicKey) (bool, []string) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, k := range s.Keys {
		if string(k.Marshal()) == string(key.Marshal()) {
			return true, nil
		}
	}
	// Keys put on the host in the test (InstallKey) count too.
	b, err := os.ReadFile(s.Home + "/.ssh/authorized_keys")
	for err == nil && len(b) > 0 {
		k, _, options, rest, perr := ssh.ParseAuthorizedKey(b)
		if perr != nil {
			break
		}
		if string(k.Marshal()) == string(key.Marshal()) {
			return true, options
		}
		b = rest
	}
	return false, nil
}

// permissions are what a key's options allow: "force-command" its command, "restrict" when set.
func permissions(options []string) *ssh.Permissions {
	p := &ssh.Permissions{Extensions: map[string]string{}}
	for _, o := range options {
		switch {
		case o == "restrict":
			p.Extensions["restrict"] = "yes"
		case strings.HasPrefix(o, `command="`) && strings.HasSuffix(o, `"`):
			p.Extensions["force-command"] = strings.ReplaceAll(o[len(`command="`):len(o)-1], `\"`, `"`)
		}
	}
	return p
}

func (s *Server) config() *ssh.ServerConfig {
	codeCallback := func(_ ssh.ConnMetadata, ask ssh.KeyboardInteractiveChallenge) (*ssh.Permissions, error) {
		answers, err := ask("", "Two-factor", []string{"Verification code: "}, []bool{false})
		if err != nil {
			return nil, err
		}
		if len(answers) == 1 && answers[0] == s.Code {
			return nil, nil
		}
		return nil, errors.New("wrong code")
	}
	c := &ssh.ServerConfig{NoClientAuth: s.None}
	c.PublicKeyCallback = func(_ ssh.ConnMetadata, key ssh.PublicKey) (*ssh.Permissions, error) {
		ok, options := s.authorized(key)
		if !ok {
			return nil, errors.New("not authorized")
		}
		if s.KeyThenCode {
			return nil, &ssh.PartialSuccessError{Next: ssh.ServerAuthCallbacks{KeyboardInteractiveCallback: codeCallback}}
		}
		return permissions(options), nil
	}
	if s.Password != "" {
		c.PasswordCallback = func(_ ssh.ConnMetadata, p []byte) (*ssh.Permissions, error) {
			if string(p) == s.Password {
				return nil, nil
			}
			return nil, errors.New("wrong password")
		}
	}
	if s.Code != "" && !s.KeyThenCode {
		c.KeyboardInteractiveCallback = codeCallback
	}
	s.mu.Lock()
	for _, k := range s.HostKeys {
		c.AddHostKey(k)
	}
	s.mu.Unlock()
	return c
}

func (s *Server) serve(c net.Conn) {
	conn, chans, reqs, err := ssh.NewServerConn(c, s.config())
	if err != nil {
		c.Close()
		return
	}
	s.mu.Lock()
	s.logins++
	s.mu.Unlock()
	go ssh.DiscardRequests(reqs)
	defer conn.Close()
	for nc := range chans {
		switch nc.ChannelType() {
		case "session":
			ch, reqs, err := nc.Accept()
			if err == nil {
				go s.session(ch, reqs, conn)
			}
		case "direct-tcpip":
			if !s.Jumps || restricted(conn.Permissions) {
				nc.Reject(ssh.Prohibited, "no jumps here")
				continue
			}
			var to struct {
				Host       string
				Port       uint32
				OriginHost string
				OriginPort uint32
			}
			if ssh.Unmarshal(nc.ExtraData(), &to) != nil {
				nc.Reject(ssh.ConnectionFailed, "bad request")
				continue
			}
			if s.JumpTo != nil && !s.JumpTo(to.Host, to.Port) {
				nc.Reject(ssh.Prohibited, "not to "+to.Host)
				continue
			}
			target, err := net.Dial("tcp", net.JoinHostPort(to.Host, fmt.Sprint(to.Port)))
			if err != nil {
				nc.Reject(ssh.ConnectionFailed, err.Error())
				continue
			}
			ch, reqs, err := nc.Accept()
			if err != nil {
				target.Close()
				continue
			}
			go ssh.DiscardRequests(reqs)
			go func() { io.Copy(ch, target); ch.CloseWrite() }()
			go func() { io.Copy(target, ch); target.Close() }()
		default:
			nc.Reject(ssh.UnknownChannelType, "no")
		}
	}
}

// restricted says a key's line had `restrict`: no terminal and no forwarding.
func restricted(p *ssh.Permissions) bool { return p != nil && p.Extensions["restrict"] != "" }

func (s *Server) session(ch ssh.Channel, reqs <-chan *ssh.Request, conn *ssh.ServerConn) {
	defer ch.Close()
	perms := conn.Permissions
	forced := ""
	if perms != nil {
		forced = perms.Extensions["force-command"]
	}
	var ptmx *os.File
	cols, rows := 80, 24
	env := append([]string{"HOME=" + s.Home, "PATH=/usr/bin:/bin", "PS1=$ "}, s.Env...)
	exit := func(cmd *exec.Cmd) {
		code := 0
		if err := cmd.Wait(); err != nil {
			var ee *exec.ExitError
			if errors.As(err, &ee) {
				if ws, ok := ee.Sys().(syscall.WaitStatus); ok && ws.Signaled() {
					sig := ws.Signal().String()
					ch.SendRequest("exit-signal", false, ssh.Marshal(struct {
						Signal     string
						CoreDumped bool
						Error      string
						Lang       string
					}{signalName(ws.Signal()), false, sig, ""}))
					return
				}
				code = ee.ExitCode()
			}
		}
		ch.SendRequest("exit-status", false, ssh.Marshal(struct{ Status uint32 }{uint32(code)}))
	}
	for req := range reqs {
		switch req.Type {
		case "pty-req":
			if restricted(perms) {
				req.Reply(false, nil)
				continue
			}
			var p struct {
				Term          string
				Cols, Rows    uint32
				Width, Height uint32
				Modes         string
			}
			ssh.Unmarshal(req.Payload, &p)
			cols, rows = int(p.Cols), int(p.Rows)
			s.mu.Lock()
			s.size = [2]int{cols, rows}
			s.env["TERM"] = p.Term
			s.mu.Unlock()
			req.Reply(true, nil)
		case "auth-agent-req@openssh.com":
			if restricted(perms) {
				req.Reply(false, nil)
				continue
			}
			socket, stop, err := agentSocket(conn)
			if err != nil {
				req.Reply(false, nil)
				continue
			}
			defer stop()
			s.mu.Lock()
			s.forwarded = conn
			s.mu.Unlock()
			env = append(env, "SSH_AUTH_SOCK="+socket)
			req.Reply(true, nil)
		case "env":
			var kv struct{ Name, Value string }
			ssh.Unmarshal(req.Payload, &kv)
			s.mu.Lock()
			s.env[kv.Name] = kv.Value
			s.mu.Unlock()
			env = append(env, kv.Name+"="+kv.Value)
			req.Reply(true, nil)
		case "window-change":
			c, r := binary.BigEndian.Uint32(req.Payload), binary.BigEndian.Uint32(req.Payload[4:])
			s.mu.Lock()
			s.size = [2]int{int(c), int(r)}
			s.mu.Unlock()
			if ptmx != nil {
				pty.Setsize(ptmx, &pty.Winsize{Cols: uint16(c), Rows: uint16(r)})
			}
		case "shell":
			if forced != "" {
				req.Reply(false, nil) // a forced command's key gets no shell here
				continue
			}
			// The tests' shell is a plain sh; a shell of the server's own is a login shell, which
			// reads its profile as one sshd starts does.
			cmd := exec.Command("/bin/sh")
			if s.Shell != "" {
				cmd = exec.Command(s.Shell, "-l")
			}
			cmd.Env, cmd.Dir = append(env, "TERM=xterm-256color"), s.Home
			f, err := pty.StartWithSize(cmd, &pty.Winsize{Cols: uint16(cols), Rows: uint16(rows)})
			if err != nil {
				req.Reply(false, nil)
				return
			}
			ptmx = f
			req.Reply(true, nil)
			go io.Copy(f, ch)
			go func() {
				io.Copy(ch, f)
			}()
			go func() {
				exit(cmd)
				ch.Close()
			}()
		case "exec":
			var e struct{ Command string }
			ssh.Unmarshal(req.Payload, &e)
			command, cmdEnv := e.Command, env
			if forced != "" {
				command, cmdEnv = forced, append(env, "SSH_ORIGINAL_COMMAND="+e.Command)
			}
			cmd := exec.Command("/bin/sh", "-c", command)
			cmd.Env, cmd.Dir = cmdEnv, s.Home
			cmd.Stdout, cmd.Stderr = ch, ch.Stderr()
			// The channel's input is copied in by a goroutine Wait does not wait for, as sshd sends
			// the exit status when the command ends, whether or not the client closed its input:
			// with ch as Stdin, Wait waited for the input's end, which a command reading its input
			// until it is stopped never sees before it exits.
			stdin, err := cmd.StdinPipe()
			if err != nil {
				req.Reply(false, nil)
				return
			}
			if err := cmd.Start(); err != nil {
				req.Reply(false, nil)
				return
			}
			go func() {
				io.Copy(stdin, ch)
				stdin.Close()
			}()
			req.Reply(true, nil)
			go func() {
				exit(cmd)
				ch.Close()
			}()
		case "subsystem":
			var sub struct{ Name string }
			ssh.Unmarshal(req.Payload, &sub)
			if sub.Name != "sftp" || !s.SFTP || forced != "" {
				req.Reply(false, nil)
				continue
			}
			if s.SFTPHandlers != nil {
				server := sftp.NewRequestServer(ch, *s.SFTPHandlers, sftp.WithStartDirectory(s.Home))
				req.Reply(true, nil)
				go func() {
					server.Serve()
					ch.Close()
				}()
				continue
			}
			server, err := sftp.NewServer(ch, sftp.WithServerWorkingDirectory(s.Home))
			if err != nil {
				req.Reply(false, nil)
				continue
			}
			req.Reply(true, nil)
			go func() {
				server.Serve()
				ch.Close()
			}()
		case "signal":
			var sig struct{ Signal string }
			ssh.Unmarshal(req.Payload, &sig)
			if ptmx != nil && sig.Signal == "HUP" {
				ptmx.Close()
			}
		default:
			if req.WantReply {
				req.Reply(req.Type == "keepalive@openssh.com", nil)
			}
		}
	}
}

func signalName(s syscall.Signal) string {
	switch s {
	case syscall.SIGHUP:
		return "HUP"
	case syscall.SIGTERM:
		return "TERM"
	case syscall.SIGKILL:
		return "KILL"
	}
	return "USR1"
}
