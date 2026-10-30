// apns.go
// Author: Kennt Kim
// Created: 2026-10-30 · Last updated: 2026-10-30
//
// Purpose: sending to Apple's Push Notification service (Docs/design/08-PUSH.md §5.2): token-based
// authentication with the team's key (an ES256 JWT), one HTTP/2 connection per environment kept
// alive with pings, and APNs's answer read into what the relay acts on. What SnowChat's
// ApnsService.ts does, with what it lacks: both environments at once, timeouts, pings, a JWT made
// again only when it may be, and the answer's reason and time kept.
//
// Notes:
// - The topic is the relay's configuration, never a request's (08-PUSH.md §3.1).
// - The JWT is remade every 50 minutes, and on ExpiredProviderToken only if the current one is at
//   least 20 minutes old: APNs answers TooManyProviderTokenUpdates to more. One goroutine remakes it
//   at a time.
// - An InvalidProviderToken marks the key failed until a send succeeds: /health says so.

package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/asn1"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"strconv"
	"sync"
	"sync/atomic"
	"time"
)

// The two environments a device's token belongs to.
const (
	Production = "production"
	Sandbox    = "sandbox"
)

// APNsConfig is what the relay sends with.
type APNsConfig struct {
	KeyID, TeamID string
	Key           *ecdsa.PrivateKey
	Topic         string
	// Hosts by environment; Apple's when empty. Tests point them at a server of their own.
	Hosts map[string]string
	// RootCAs for the hosts; the system's when nil.
	RootCAs *x509.CertPool
}

// APNs sends notifications.
type APNs struct {
	cfg     APNsConfig
	clients map[string]*http.Client

	mu      sync.Mutex
	jwt     string
	madeAt  time.Time
	now     func() time.Time
	failed  atomic.Bool // the key was refused (InvalidProviderToken)
	counter *Counters
}

// Message is one notification to send.
type Message struct {
	Environment string
	Token       string
	PushType    string // "alert" or "background"
	Priority    int    // 10 or 5
	Expiration  time.Time
	CollapseID  string
	Payload     []byte
}

// Answer is APNs's: its status, its reason and, for 410, when it learned the token was gone.
type Answer struct {
	Status    int
	Reason    string
	Timestamp int64 // milliseconds, with 410
}

// NewAPNs makes a sender.
func NewAPNs(cfg APNsConfig, counters *Counters) *APNs {
	if cfg.Hosts == nil {
		cfg.Hosts = map[string]string{
			Production: "https://api.push.apple.com",
			Sandbox:    "https://api.sandbox.push.apple.com",
		}
	}
	a := &APNs{cfg: cfg, clients: map[string]*http.Client{}, now: time.Now, counter: counters}
	for env := range cfg.Hosts {
		transport := &http.Transport{
			ForceAttemptHTTP2: true,
			TLSClientConfig:   &tls.Config{RootCAs: cfg.RootCAs, MinVersion: tls.VersionTLS12},
			IdleConnTimeout:   0,
			HTTP2: &http.HTTP2Config{
				SendPingTimeout: 60 * time.Second, // a ping after a minute without frames
				PingTimeout:     15 * time.Second,
			},
		}
		a.clients[env] = &http.Client{Transport: transport, Timeout: 10 * time.Second}
	}
	return a
}

// Failed says whether APNs last refused the key.
func (a *APNs) Failed() bool { return a.failed.Load() }

// Send sends m and returns APNs's answer; err only when no answer came.
func (a *APNs) Send(ctx context.Context, m Message) (Answer, error) {
	client, ok := a.clients[m.Environment]
	if !ok {
		return Answer{}, fmt.Errorf("environment %q", m.Environment)
	}
	answer, err := a.send(ctx, client, m)
	if err == nil && answer.Status == http.StatusForbidden && answer.Reason == "ExpiredProviderToken" {
		if a.remake(20 * time.Minute) {
			answer, err = a.send(ctx, client, m)
		}
	}
	return answer, err
}

func (a *APNs) send(ctx context.Context, client *http.Client, m Message) (Answer, error) {
	token, err := a.token()
	if err != nil {
		return Answer{}, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		a.cfg.Hosts[m.Environment]+"/3/device/"+m.Token, bytes.NewReader(m.Payload))
	if err != nil {
		return Answer{}, err
	}
	req.Header.Set("authorization", "bearer "+token)
	req.Header.Set("apns-topic", a.cfg.Topic)
	req.Header.Set("apns-push-type", m.PushType)
	req.Header.Set("apns-priority", strconv.Itoa(m.Priority))
	req.Header.Set("apns-expiration", strconv.FormatInt(m.Expiration.Unix(), 10))
	if m.CollapseID != "" {
		req.Header.Set("apns-collapse-id", m.CollapseID)
	}
	req.Header.Set("content-type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return Answer{}, err
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	answer := Answer{Status: resp.StatusCode}
	if resp.StatusCode != http.StatusOK {
		var reason struct {
			Reason    string `json:"reason"`
			Timestamp int64  `json:"timestamp"`
		}
		_ = json.Unmarshal(body, &reason)
		answer.Reason, answer.Timestamp = reason.Reason, reason.Timestamp
	}
	switch {
	case answer.Status == http.StatusOK:
		a.failed.Store(false)
	case answer.Status == http.StatusForbidden && answer.Reason == "InvalidProviderToken":
		a.failed.Store(true)
	}
	if a.counter != nil {
		a.counter.Answer(answer)
	}
	return answer, nil
}

// token is the JWT in use, made again after 50 minutes.
func (a *APNs) token() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.jwt != "" && a.now().Sub(a.madeAt) < 50*time.Minute {
		return a.jwt, nil
	}
	return a.makeLocked()
}

// remake makes the JWT again if the current one is at least `age` old; it says whether it did.
func (a *APNs) remake(age time.Duration) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.now().Sub(a.madeAt) < age {
		return false
	}
	_, err := a.makeLocked()
	return err == nil
}

func (a *APNs) makeLocked() (string, error) {
	now := a.now()
	header, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": a.cfg.KeyID})
	claims, _ := json.Marshal(map[string]any{"iss": a.cfg.TeamID, "iat": now.Unix()})
	enc := base64.RawURLEncoding
	unsigned := enc.EncodeToString(header) + "." + enc.EncodeToString(claims)
	sum := sha256.Sum256([]byte(unsigned))
	der, err := ecdsa.SignASN1(rand.Reader, a.cfg.Key, sum[:])
	if err != nil {
		return "", err
	}
	var sig struct{ R, S *big.Int }
	if _, err := asn1.Unmarshal(der, &sig); err != nil {
		return "", err
	}
	raw := make([]byte, 64)
	sig.R.FillBytes(raw[:32])
	sig.S.FillBytes(raw[32:])
	a.jwt = unsigned + "." + enc.EncodeToString(raw)
	a.madeAt = now
	return a.jwt, nil
}

// LoadKey reads the team's APNs key (.p8, a PKCS#8 P-256 key in PEM).
func LoadKey(pemBytes []byte) (*ecdsa.PrivateKey, error) {
	block, _ := pem.Decode(pemBytes)
	if block == nil {
		return nil, errors.New("APNs key: no PEM block")
	}
	key, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, fmt.Errorf("APNs key: %w", err)
	}
	ec, ok := key.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("APNs key: not an EC key")
	}
	return ec, nil
}
