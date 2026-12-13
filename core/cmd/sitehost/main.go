// main.go
// Author: Kennt Kim
// Created: 2026-11-01 · Last updated: 2026-12-13
//
// Purpose: a demo SSH host for the website's recordings (scripts/site-media/README.md): the app in
// a simulator logs in to it as it would to a server, and what the pictures show is the demo's —
// "sam@studio", a home of demo projects — never this Mac's user, files or name. It is the core's
// test server (internal/sshtest) on a port of this Mac's loopback, with a login shell, SFTP and
// forwards to its own loopback, behind a front that can make the network go away: a request to
// the control address drops every connection and refuses new ones for as long as it asks, so a
// recording shows a shell that lives through a lost connection.
//
//   sitehost -dir <folder>       the host key (made once, kept)
//            -home <folder>       the demo home (<dir>/home when not given)
//            -listen 127.0.0.1:2222   where the app connects
//            -control 127.0.0.1:2299  POST /drop?seconds=8 drops and refuses; GET /health
//
// Notes:
// - Never for anything but recordings: it runs what it is asked as this Mac's user, with no
//   sandbox, as the tests' server does. So it takes no password, only the keys in the demo home's
//   .ssh/authorized_keys — the recording simulators' device keys, put there by studio.sh — and
//   listens on loopback only, which a simulator shares.
// - Files over SFTP are fenced (jail.go): the demo home as itself, every other path a root of the
//   demo's own, so no folder or disk of this Mac's is listed (the app lists a Mac's disks from
//   /Volumes).
// - Forwards (direct-tcpip) reach this Mac's loopback only: a page beside a shell is a port of the
//   shell's machine (Docs/help/files.md), and nothing else is the demo's to reach.
// - Any user name logs in; the shells and commands are this Mac's user's, with HOME, USER and the
//   prompt the demo's (<folder>/home/.zshrc, written by scripts/site-media/studio.sh).
// - A keeper started over it keeps its folder under the demo home (~/Library/Application
//   Support/SpectaShell), apart from this Mac's own keepers.

package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/pem"
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"time"

	"github.com/kennss/spectashell/core/internal/sshtest"
	"golang.org/x/crypto/ssh"
)

func main() {
	dir := flag.String("dir", "", "the folder of the host key")
	homeFlag := flag.String("home", "", "the demo home; <dir>/home when not given")
	listen := flag.String("listen", "127.0.0.1:2222", "where the app connects")
	control := flag.String("control", "127.0.0.1:2299", "the control address")
	flag.Parse()
	if *dir == "" {
		log.Fatal("sitehost: -dir is required")
	}
	key, err := hostKey(filepath.Join(*dir, "host_ed25519"))
	if err != nil {
		log.Fatal(err)
	}
	home := *homeFlag
	if home == "" {
		home = filepath.Join(*dir, "home")
	}
	if err := os.MkdirAll(home, 0o700); err != nil {
		log.Fatal(err)
	}

	// Files over SFTP, fenced (jail.go): the demo home, and a root of the demo's own for everything else.
	fence := jail{root: filepath.Join(*dir, "root"), home: home}
	if err := makeRoot(fence.root, home); err != nil {
		log.Fatal(err)
	}
	handlers := fence.handlers()
	server := &sshtest.Server{
		HostKeys:     []ssh.Signer{key},
		SFTP:         true,
		SFTPHandlers: &handlers,
		Jumps:        true,
		JumpTo:       func(host string, _ uint32) bool { return host == "localhost" || host == "127.0.0.1" || host == "::1" },
		Home:         home,
		Shell:        "/bin/zsh",
		Env: []string{
			"PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
			"SHELL=/bin/zsh", "USER=sam", "LOGNAME=sam", "LANG=en_US.UTF-8", "ZDOTDIR=" + home,
		},
	}
	inner, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		log.Fatal(err)
	}
	go server.Serve(inner)

	front := &front{to: inner.Addr().String(), server: server}
	outer, err := net.Listen("tcp", *listen)
	if err != nil {
		log.Fatal(err)
	}
	go front.serve(outer)

	http.HandleFunc("/drop", func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "POST it", http.StatusMethodNotAllowed)
			return
		}
		seconds, err := strconv.ParseFloat(r.URL.Query().Get("seconds"), 64)
		if err != nil || seconds < 0 || seconds > 600 {
			http.Error(w, "seconds: 0 to 600", http.StatusBadRequest)
			return
		}
		n := front.drop(time.Duration(seconds * float64(time.Second)))
		fmt.Fprintf(w, "dropped %d, refusing for %gs\n", n, seconds)
	})
	http.HandleFunc("/health", func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprintf(w, "ok %s\n", ssh.FingerprintSHA256(key.PublicKey()))
	})
	log.Printf("sitehost: %s (home %s), control %s, host key %s", *listen, home, *control,
		ssh.FingerprintSHA256(key.PublicKey()))
	log.Fatal(http.ListenAndServe(*control, nil))
}

// front passes connections to the server, and drops and refuses them on request.
type front struct {
	to     string
	server *sshtest.Server

	mu    sync.Mutex
	conns map[net.Conn]bool
	until time.Time // refusing until then
}

func (f *front) serve(ln net.Listener) {
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		f.mu.Lock()
		down := time.Now().Before(f.until)
		if !down {
			if f.conns == nil {
				f.conns = map[net.Conn]bool{}
			}
			f.conns[c] = true
		}
		f.mu.Unlock()
		if down {
			c.Close()
			continue
		}
		go f.pass(c)
	}
}

func (f *front) pass(c net.Conn) {
	defer func() {
		f.mu.Lock()
		delete(f.conns, c)
		f.mu.Unlock()
		c.Close()
	}()
	up, err := net.Dial("tcp", f.to)
	if err != nil {
		return
	}
	defer up.Close()
	done := make(chan struct{}, 2)
	go func() { io.Copy(up, c); done <- struct{}{} }()
	go func() { io.Copy(c, up); done <- struct{}{} }()
	<-done
}

// drop closes every connection and refuses new ones for d; it returns how many it closed.
func (f *front) drop(d time.Duration) int {
	f.mu.Lock()
	f.until = time.Now().Add(d)
	n := len(f.conns)
	for c := range f.conns {
		c.Close()
	}
	f.conns = map[net.Conn]bool{}
	f.mu.Unlock()
	f.server.DropAll()
	return n
}

// hostKey reads the host key at path, making it the first time, so the app trusts the same key
// from one recording to the next.
func hostKey(path string) (ssh.Signer, error) {
	if b, err := os.ReadFile(path); err == nil {
		return ssh.ParsePrivateKey(b)
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	block, err := ssh.MarshalPrivateKey(priv, "sitehost")
	if err != nil {
		return nil, err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return nil, err
	}
	if err := os.WriteFile(path, pem.EncodeToMemory(block), 0o600); err != nil {
		return nil, err
	}
	return ssh.NewSignerFromKey(priv)
}
