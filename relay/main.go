// main.go
// Author: Kennt Kim
// Created: 2026-10-30 · Last updated: 2026-10-30
//
// Purpose: spectashell-push, SpectaShell's push relay (Docs/design/08-PUSH.md §5, §7): it takes a
// host's sealed notification and sends it to the device through APNs, reading nothing of it and
// keeping none. It runs as a container of its own on Calida Lab's droplet, behind nginx and
// Cloudflare at push.calidalab.ai.
//
// Usage:
//   spectashell-push [serve]
//       the relay; its settings from the environment (below)
//   spectashell-push healthcheck
//       asks the running relay's /health; exit 0 when healthy (the container's check: a scratch
//       image has no curl)
//
// Notes:
// - Environment: RELAY_LISTEN (default 0.0.0.0:3300; published on the droplet's 127.0.0.1 only),
//   RELAY_DB (/data/relay.db), RELAY_APNS_KEY_FILE (/run/secrets/apns.p8, mode 0400, read-only),
//   RELAY_APNS_KEY_ID, RELAY_APNS_TEAM_ID, RELAY_TOPIC (ai.calidalab.sdterm) — the topic is the
//   relay's own, never a request's (08-PUSH.md §3.1) — and RELAY_BACKUPS (/data/backups), where it
//   writes a copy of its store every night, the last 7 kept, for the droplet to send elsewhere.
// - It logs no request: hourly counts, and lines starting ALERT for what needs a person.

package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	log.SetFlags(0)
	command := "serve"
	if len(os.Args) > 1 {
		command = os.Args[1]
	}
	var err error
	switch command {
	case "serve":
		err = serve()
	case "healthcheck":
		err = healthcheck()
	default:
		err = fmt.Errorf("unknown command %q", command)
	}
	if err != nil {
		log.Print(err)
		os.Exit(1)
	}
}

func env(name, fallback string) string {
	if v := os.Getenv(name); v != "" {
		return v
	}
	return fallback
}

func serve() error {
	keyPEM, err := os.ReadFile(env("RELAY_APNS_KEY_FILE", "/run/secrets/apns.p8"))
	if err != nil {
		return err
	}
	key, err := LoadKey(keyPEM)
	if err != nil {
		return err
	}
	keyID, teamID := os.Getenv("RELAY_APNS_KEY_ID"), os.Getenv("RELAY_APNS_TEAM_ID")
	if keyID == "" || teamID == "" {
		return errors.New("RELAY_APNS_KEY_ID and RELAY_APNS_TEAM_ID are needed")
	}
	store, err := OpenStore(env("RELAY_DB", "/data/relay.db"))
	if err != nil {
		return err
	}
	defer store.Close()
	counters := NewCounters()
	apns := NewAPNs(APNsConfig{KeyID: keyID, TeamID: teamID, Key: key, Topic: env("RELAY_TOPIC", "ai.calidalab.sdterm")},
		counters)
	server := NewServer(store, apns, counters)
	server.Backups = env("RELAY_BACKUPS", "/data/backups")

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	go server.Maintain(ctx)
	httpServer := &http.Server{Addr: env("RELAY_LISTEN", "0.0.0.0:3300"), Handler: server.Handler(),
		ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 30 * time.Second,
		IdleTimeout: 2 * time.Minute}
	go func() {
		<-ctx.Done()
		// Drain what is on its way to APNs before stopping.
		shutdown, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		_ = httpServer.Shutdown(shutdown)
	}()
	log.Printf("spectashell-push listening on %s, topic %s", httpServer.Addr, apns.cfg.Topic)
	if err := httpServer.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

func healthcheck() error {
	client := &http.Client{Timeout: 5 * time.Second}
	addr := env("RELAY_LISTEN", "0.0.0.0:3300")
	if len(addr) > 8 && addr[:8] == "0.0.0.0:" {
		addr = "127.0.0.1:" + addr[8:]
	}
	resp, err := client.Get("http://" + addr + "/health")
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("health: %d", resp.StatusCode)
	}
	return nil
}
