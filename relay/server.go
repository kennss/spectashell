// server.go
// Author: Kennt Kim
// Created: 2026-10-30 · Last updated: 2026-10-30
//
// Purpose: the push relay's API (Docs/design/08-PUSH.md §5.1): a device registers and proves its
// APNs token, adds and removes its hosts' keys, refreshes and withdraws; a host pushes. Every
// request but the time is signed — by a host's key, or the device's management or withdrawal key —
// over its method, path, time, nonce and raw body (engine/host/pushwire), checked before the
// body is read. The relay checks, forwards to APNs and forgets.
//
// Notes:
// - Answers to a host's push: 202 sent; 404 a key it does not know (the host keeps its file and
//   tries later: a relay that lost its store must not make every host forget); 410 a key deleted —
//   by the device, or by APNs's answer — and only then the host deletes its file; 429 with
//   Retry-After; 503 to try later. Every answer carries the relay's time (X-Push-Server-Time).
// - Bodies are at most 16 KiB, parsed strictly: an unknown or a repeated key is refused.
// - Nothing is logged per request; failures that need a person are logged with ALERT.

package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"

	push "github.com/kennss/spectashell-keeper/host/pushwire"
)

// Window is how far a request's time may be from the relay's.
const Window = 5 * time.Minute

// The sealed payload's limit in base64: the whole APNs payload stays under its 4 KiB.
const sealedLimit = 3000

// Server is the relay.
type Server struct {
	store    *Store
	apns     *APNs
	limits   *Limits
	nonces   *Nonces
	counters *Counters
	started  time.Time
	now      func() time.Time
	// AddressHeader is where the client's address is, set by the proxy in front (nginx's X-Real-IP).
	AddressHeader string
	// retryPause is the pause before trying APNs again after its trouble.
	retryPause time.Duration
	// Backups is the folder of the nightly copies of the store; none are made when empty.
	Backups string
}

func NewServer(store *Store, apns *APNs, counters *Counters) *Server {
	now := time.Now
	return &Server{store: store, apns: apns, limits: NewLimits(), nonces: NewNonces(Window),
		counters: counters, started: now(), now: now, AddressHeader: "X-Real-IP", retryPause: 500 * time.Millisecond}
}

// Handler is the relay's routes.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/time", s.time)
	mux.HandleFunc("GET /health", s.health)
	mux.HandleFunc("POST /v1/devices", s.register)
	mux.HandleFunc("POST /v1/devices/{id}/activate", s.activate)
	mux.HandleFunc("PUT /v1/devices/{id}", s.refresh)
	mux.HandleFunc("GET /v1/devices/{id}", s.status)
	mux.HandleFunc("DELETE /v1/devices/{id}", s.withdraw)
	mux.HandleFunc("PUT /v1/devices/{id}/keys/{key}", s.addKey)
	mux.HandleFunc("DELETE /v1/devices/{id}/keys/{key}", s.removeKey)
	mux.HandleFunc("POST /v1/push", s.push)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set(push.ServerTime, strconv.FormatInt(s.now().Unix(), 10))
		w.Header().Set("Cache-Control", "no-store")
		r.Body = http.MaxBytesReader(w, r.Body, 16<<10)
		mux.ServeHTTP(w, r)
	})
}

// Every hour: the counts, the limits and the stale registrations; every minute, the nonces.
func (s *Server) Maintain(ctx context.Context) {
	minute := time.NewTicker(time.Minute)
	hour := time.NewTicker(time.Hour)
	defer minute.Stop()
	defer hour.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-minute.C:
			s.nonces.Forget(s.now())
		case <-hour.C:
			now := s.now()
			s.limits.Forget(now)
			s.counters.Log()
			const day = 24 * 60 * 60
			if _, err := s.store.Sweep(ctx, now.Unix(), now.Unix()-180*day, now.Unix()-60*60, now.Unix()-400*day); err != nil {
				log.Printf("ALERT sweep: %v", err)
			}
			if err := s.backup(ctx, now); err != nil {
				log.Printf("ALERT backup: %v", err)
			}
		}
	}
}

// backup writes the day's copy of the store, once a day, and keeps the last 7.
func (s *Server) backup(ctx context.Context, now time.Time) error {
	if s.Backups == "" {
		return nil
	}
	if err := os.MkdirAll(s.Backups, 0o700); err != nil {
		return err
	}
	name := filepath.Join(s.Backups, "relay-"+now.UTC().Format("20060102")+".db")
	if _, err := os.Stat(name); err == nil {
		return nil
	}
	if err := s.store.Backup(ctx, name+".part"); err != nil {
		return err
	}
	if err := os.Rename(name+".part", name); err != nil {
		return err
	}
	old, _ := filepath.Glob(filepath.Join(s.Backups, "relay-*.db"))
	sort.Strings(old)
	for len(old) > 7 {
		_ = os.Remove(old[0])
		old = old[1:]
	}
	return nil
}

// --- answers

type apiError struct {
	Code    string `json:"code"`
	Message string `json:"message,omitempty"`
	Time    int64  `json:"time"`
}

func (s *Server) fail(w http.ResponseWriter, status int, code, message string) {
	s.writeJSON(w, status, apiError{Code: code, Message: message, Time: s.now().Unix()})
}

func (s *Server) writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func (s *Server) time(w http.ResponseWriter, r *http.Request) {
	s.writeJSON(w, http.StatusOK, map[string]int64{"time": s.now().Unix()})
}

func (s *Server) health(w http.ResponseWriter, r *http.Request) {
	if s.apns.Failed() || !s.store.Writable(r.Context()) {
		w.WriteHeader(http.StatusServiceUnavailable)
		return
	}
	w.WriteHeader(http.StatusOK)
}

// --- signed requests

// signed is a request read and checked for its time and nonce, its signature still to check.
type signed struct {
	body      []byte
	what      push.Signed
	signature []byte
}

// read reads r's body and its time, nonce and signature headers; it answers and returns false when
// any is wrong. The signature itself is checked by the caller, who knows the key.
func (s *Server) read(w http.ResponseWriter, r *http.Request) (signed, bool) {
	var req signed
	body, err := io.ReadAll(r.Body)
	if err != nil {
		s.fail(w, http.StatusRequestEntityTooLarge, "too_large", "")
		return req, false
	}
	t := r.Header.Get(push.TimeHeader)
	ts, err := strconv.ParseInt(t, 10, 64)
	now := s.now()
	if err != nil || ts < now.Add(-Window).Unix() || ts > now.Add(Window).Unix() || ts < s.started.Unix()-1 {
		s.counters.Refused()
		s.fail(w, http.StatusUnauthorized, "bad_time", "the request's time is not the relay's")
		return req, false
	}
	nonce := r.Header.Get(push.NonceHeader)
	if raw, err := base64.StdEncoding.DecodeString(nonce); err != nil || len(raw) != 16 {
		s.counters.Refused()
		s.fail(w, http.StatusBadRequest, "bad_nonce", "")
		return req, false
	}
	sig, err := base64.StdEncoding.DecodeString(r.Header.Get(push.SignatureHeader))
	if err != nil || len(sig) != ed25519.SignatureSize {
		s.counters.Refused()
		s.fail(w, http.StatusUnauthorized, "bad_signature", "")
		return req, false
	}
	req = signed{body: body, signature: sig,
		what: push.Signed{Method: r.Method, Path: r.URL.Path, Time: t, Nonce: nonce}}
	return req, true
}

// verified checks req's signature with one of keys and, only then, its nonce; it answers and
// returns false when neither holds.
func (s *Server) verified(w http.ResponseWriter, req signed, keys ...[]byte) bool {
	for _, key := range keys {
		if push.Verify(ed25519.PublicKey(key), req.what, req.body, req.signature) {
			if !s.nonces.Fresh(req.what.Nonce, s.now()) {
				s.counters.Refused()
				s.fail(w, http.StatusUnauthorized, "replayed", "")
				return false
			}
			return true
		}
	}
	s.counters.Refused()
	s.fail(w, http.StatusUnauthorized, "bad_signature", "")
	return false
}

// decode parses body into v strictly: no unknown key, no key twice, nothing after.
func decode(body []byte, v any) error {
	if err := noDuplicateKeys(body); err != nil {
		return err
	}
	d := json.NewDecoder(bytes.NewReader(body))
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return err
	}
	if d.More() {
		return errors.New("more than one value")
	}
	return nil
}

// noDuplicateKeys refuses a JSON object, at any depth, that names a key twice.
func noDuplicateKeys(body []byte) error {
	d := json.NewDecoder(bytes.NewReader(body))
	var walk func() error
	walk = func() error {
		t, err := d.Token()
		if err != nil {
			return err
		}
		switch t {
		case json.Delim('{'):
			seen := map[string]bool{}
			for d.More() {
				k, err := d.Token()
				if err != nil {
					return err
				}
				key, _ := k.(string)
				if seen[key] {
					return fmt.Errorf("key %q twice", key)
				}
				seen[key] = true
				if err := walk(); err != nil {
					return err
				}
			}
			_, err = d.Token()
			return err
		case json.Delim('['):
			for d.More() {
				if err := walk(); err != nil {
					return err
				}
			}
			_, err = d.Token()
			return err
		}
		return nil
	}
	return walk()
}

func randomID(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

func publicKey(s string) ([]byte, bool) {
	b, err := base64.StdEncoding.DecodeString(s)
	return b, err == nil && len(b) == ed25519.PublicKeySize
}

var tokenPattern = regexp.MustCompile(`^[0-9a-f]{64,200}$`)

// --- devices

type registration struct {
	Token       string `json:"token"`
	Environment string `json:"environment"`
	Management  string `json:"management"`
	Withdrawal  string `json:"withdrawal"`
}

func (s *Server) register(w http.ResponseWriter, r *http.Request) {
	if ok, wait := s.limits.Register(s.address(r), s.now()); !ok {
		s.tooMany(w, wait)
		return
	}
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	// The management key is in the body: the body is parsed for it, then the signature is checked
	// against it before anything else in it is used.
	var reg registration
	if err := decode(req.body, &reg); err != nil {
		s.fail(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	management, ok1 := publicKey(reg.Management)
	withdrawal, ok2 := publicKey(reg.Withdrawal)
	if !ok1 || !ok2 {
		s.fail(w, http.StatusBadRequest, "bad_key", "")
		return
	}
	if !s.verified(w, req, management) {
		return
	}
	reg.Token = strings.ToLower(reg.Token)
	if !tokenPattern.MatchString(reg.Token) || (reg.Environment != Production && reg.Environment != Sandbox) {
		s.fail(w, http.StatusBadRequest, "bad_token", "")
		return
	}
	now := s.now().Unix()
	d := Device{ID: randomID(16), Token: reg.Token, Environment: reg.Environment, Management: management,
		Withdrawal: withdrawal, Challenge: randomID(16), TokenAt: now, SeenAt: now, CreatedAt: now}
	if err := s.store.AddDevice(r.Context(), d); err != nil {
		s.internal(w, "register", err)
		return
	}
	s.counters.Register()
	if !s.challenge(w, r, d) {
		_ = s.store.Withdraw(context.WithoutCancel(r.Context()), d.ID, now)
		return
	}
	s.writeJSON(w, http.StatusCreated, map[string]string{"device_id": d.ID})
}

// challenge sends d its challenge by a silent push; a token APNs refuses is answered 422 at once,
// so a wrong environment shows now rather than as silence later (08-PUSH.md §3.1).
func (s *Server) challenge(w http.ResponseWriter, r *http.Request, d Device) bool {
	payload, _ := json.Marshal(map[string]any{"aps": map[string]any{"content-available": 1}, "challenge": d.Challenge})
	answer, err := s.send(r.Context(), Message{Environment: d.Environment, Token: d.Token, PushType: "background",
		Priority: 5, Expiration: s.now().Add(10 * time.Minute), Payload: payload})
	if err != nil {
		s.fail(w, http.StatusServiceUnavailable, "apns_unavailable", "")
		return false
	}
	if answer.Status != http.StatusOK {
		s.fail(w, http.StatusUnprocessableEntity, "token_refused", answer.Reason)
		return false
	}
	return true
}

// device loads the device of the path, answering 404 when there is none.
func (s *Server) device(w http.ResponseWriter, r *http.Request) (Device, bool) {
	d, err := s.store.Device(r.Context(), r.PathValue("id"))
	if errors.Is(err, errNotFound) {
		s.fail(w, http.StatusNotFound, "unknown_device", "")
		return d, false
	}
	if err != nil {
		s.internal(w, "device", err)
		return d, false
	}
	return d, true
}

func (s *Server) activate(w http.ResponseWriter, r *http.Request) {
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	d, ok := s.device(w, r)
	if !ok || !s.verified(w, req, d.Management) {
		return
	}
	var body struct {
		Challenge string `json:"challenge"`
	}
	if err := decode(req.body, &body); err != nil {
		s.fail(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	if d.Active || d.Challenge == "" || subtle.ConstantTimeCompare([]byte(body.Challenge), []byte(d.Challenge)) != 1 {
		s.fail(w, http.StatusForbidden, "bad_challenge", "")
		return
	}
	if err := s.store.Activate(r.Context(), d.ID, s.now().Unix()); err != nil {
		s.internal(w, "activate", err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) refresh(w http.ResponseWriter, r *http.Request) {
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	d, ok := s.device(w, r)
	if !ok || !s.verified(w, req, d.Management) {
		return
	}
	var body struct {
		Token       string `json:"token"`
		Environment string `json:"environment"`
	}
	if err := decode(req.body, &body); err != nil {
		s.fail(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	body.Token = strings.ToLower(body.Token)
	if !tokenPattern.MatchString(body.Token) || (body.Environment != Production && body.Environment != Sandbox) {
		s.fail(w, http.StatusBadRequest, "bad_token", "")
		return
	}
	changed := body.Token != d.Token || body.Environment != d.Environment
	challenge := d.Challenge
	if changed {
		challenge = randomID(16)
	}
	if err := s.store.Refresh(r.Context(), d.ID, body.Token, body.Environment, challenge, s.now().Unix()); err != nil {
		s.internal(w, "refresh", err)
		return
	}
	if changed {
		// A new token is proven as the first one was; until then the device is not active.
		d.Token, d.Environment, d.Challenge = body.Token, body.Environment, challenge
		if !s.challenge(w, r, d) {
			return
		}
	}
	s.writeJSON(w, http.StatusOK, map[string]bool{"active": d.Active && !changed, "challenged": changed})
}

func (s *Server) status(w http.ResponseWriter, r *http.Request) {
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	d, ok := s.device(w, r)
	if !ok || !s.verified(w, req, d.Management) {
		return
	}
	keys, err := s.store.Keys(r.Context(), d.ID)
	if err != nil {
		s.internal(w, "keys", err)
		return
	}
	s.writeJSON(w, http.StatusOK, map[string]any{"active": d.Active, "broken": d.Broken, "keys": keys})
}

func (s *Server) withdraw(w http.ResponseWriter, r *http.Request) {
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	d, ok := s.device(w, r)
	// The withdrawal key, synced to the user's other devices, may do this and nothing else.
	if !ok || !s.verified(w, req, d.Management, d.Withdrawal) {
		return
	}
	if err := s.store.Withdraw(r.Context(), d.ID, s.now().Unix()); err != nil {
		s.internal(w, "withdraw", err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (s *Server) addKey(w http.ResponseWriter, r *http.Request) {
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	d, ok := s.device(w, r)
	if !ok || !s.verified(w, req, d.Management) {
		return
	}
	if !d.Active {
		s.fail(w, http.StatusConflict, "not_active", "")
		return
	}
	var body struct {
		Public string `json:"public"`
	}
	if err := decode(req.body, &body); err != nil {
		s.fail(w, http.StatusBadRequest, "bad_body", err.Error())
		return
	}
	public, ok := publicKey(body.Public)
	if !ok || push.KeyID(public) != r.PathValue("key") {
		s.fail(w, http.StatusBadRequest, "bad_key", "the key's id is a hash of the key")
		return
	}
	err := s.store.AddKey(r.Context(), HostKey{KeyID: r.PathValue("key"), DeviceID: d.ID, Public: public}, s.now().Unix())
	switch {
	case errors.Is(err, errKeyTaken):
		s.fail(w, http.StatusConflict, "key_taken", "")
	case err != nil:
		s.internal(w, "add key", err)
	default:
		w.WriteHeader(http.StatusNoContent)
	}
}

func (s *Server) removeKey(w http.ResponseWriter, r *http.Request) {
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	d, ok := s.device(w, r)
	if !ok || !s.verified(w, req, d.Management) {
		return
	}
	err := s.store.RemoveKey(r.Context(), d.ID, r.PathValue("key"), s.now().Unix())
	switch {
	case errors.Is(err, errNotFound):
		s.fail(w, http.StatusNotFound, "unknown_key", "")
	case err != nil:
		s.internal(w, "remove key", err)
	default:
		w.WriteHeader(http.StatusNoContent)
	}
}

// --- pushes

var tagPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)

func (s *Server) push(w http.ResponseWriter, r *http.Request) {
	req, ok := s.read(w, r)
	if !ok {
		return
	}
	keyID := r.Header.Get(push.KeyHeader)
	key, d, err := s.store.Key(r.Context(), keyID)
	switch {
	case errors.Is(err, errTombstoned):
		s.fail(w, http.StatusGone, "key_removed", "")
		return
	case errors.Is(err, errNotFound):
		s.fail(w, http.StatusNotFound, "unknown_key", "")
		return
	case err != nil:
		s.internal(w, "key", err)
		return
	}
	if !s.verified(w, req, key.Public) {
		return
	}
	var p push.PushRequest
	if err := decode(req.body, &p); err != nil || p.KeyID != keyID || !tagPattern.MatchString(p.Tag) {
		s.fail(w, http.StatusBadRequest, "bad_body", "")
		return
	}
	if p.Interruption != push.TimeSensitive && p.Interruption != push.Active && p.Interruption != push.Passive {
		s.fail(w, http.StatusBadRequest, "bad_interruption", "")
		return
	}
	if len(p.Sealed) > sealedLimit {
		s.fail(w, http.StatusRequestEntityTooLarge, "too_large", "")
		return
	}
	if raw, err := base64.StdEncoding.DecodeString(p.Sealed); err != nil || len(raw) <= push.EncapsulatedKeySize {
		s.fail(w, http.StatusBadRequest, "bad_sealed", "")
		return
	}
	if !d.Active || d.Broken {
		// The device must register again; the host keeps its file and tries later.
		s.fail(w, http.StatusNotFound, "device_unavailable", "")
		return
	}
	if ok, wait := s.limits.Push(keyID, d.ID, p.Interruption == push.TimeSensitive, s.now()); !ok {
		s.counters.Limited()
		s.tooMany(w, wait)
		return
	}
	priority := 5
	if p.Urgent {
		priority = 10
	}
	answer, err := s.send(r.Context(), Message{Environment: d.Environment, Token: d.Token, PushType: "alert",
		Priority: priority, Expiration: s.now().Add(time.Hour), CollapseID: push.CollapseID(keyID, p.Tag),
		Payload: alert(keyID, p)})
	if err != nil {
		s.fail(w, http.StatusServiceUnavailable, "apns_unavailable", "")
		return
	}
	s.answer(w, r, d, answer)
}

// alert is what APNs carries to the device: a plain text to fall back on, the host key that signed
// (which names the host on the device, never the sealed part, 08-PUSH.md §6), the sealed bytes.
func alert(keyID string, p push.PushRequest) []byte {
	thread := sha256.Sum256([]byte(keyID))
	aps := map[string]any{
		"alert":              map[string]string{"title-loc-key": "PUSH_TITLE", "loc-key": "PUSH_BODY"},
		"mutable-content":    1,
		"thread-id":          hex.EncodeToString(thread[:8]),
		"interruption-level": p.Interruption,
	}
	switch p.Interruption {
	case push.TimeSensitive:
		aps["relevance-score"] = 1.0
		aps["sound"] = "default"
	case push.Active:
		aps["relevance-score"] = 0.5
		aps["sound"] = "default"
	default:
		aps["relevance-score"] = 0.2
	}
	b, _ := json.Marshal(map[string]any{"aps": aps, "k": keyID, "s": p.Sealed})
	return b
}

// send sends m, trying again twice after APNs's own trouble (a 500, a 503, no answer).
func (s *Server) send(ctx context.Context, m Message) (Answer, error) {
	var answer Answer
	var err error
	for attempt := 0; attempt < 3; attempt++ {
		if attempt > 0 {
			select {
			case <-ctx.Done():
				return answer, ctx.Err()
			case <-time.After(s.retryPause * time.Duration(attempt*attempt)):
			}
		}
		answer, err = s.apns.Send(ctx, m)
		if err == nil && answer.Status != http.StatusInternalServerError && answer.Status != http.StatusServiceUnavailable {
			return answer, nil
		}
	}
	if err == nil {
		err = fmt.Errorf("APNs %d %s", answer.Status, answer.Reason)
	}
	return answer, err
}

// answer turns APNs's answer into the host's, acting on what concerns the device or the relay
// (08-PUSH.md §5.2).
func (s *Server) answer(w http.ResponseWriter, r *http.Request, d Device, a Answer) {
	ctx := context.WithoutCancel(r.Context())
	now := s.now().Unix()
	switch {
	case a.Status == http.StatusOK:
		s.counters.Push()
		w.WriteHeader(http.StatusAccepted)
	case a.Status == http.StatusGone && (a.Reason == "Unregistered" || a.Reason == "ExpiredToken"):
		// Gone from the device — unless the token was given again after APNs learned it was gone.
		if a.Timestamp == 0 || d.TokenAt*1000 <= a.Timestamp {
			if err := s.store.Withdraw(ctx, d.ID, now); err != nil {
				log.Printf("ALERT withdraw: %v", err)
			}
			s.fail(w, http.StatusGone, "key_removed", "")
			return
		}
		s.fail(w, http.StatusServiceUnavailable, "apns_unavailable", "")
	case a.Status == http.StatusBadRequest && a.Reason == "DeviceTokenNotForTopic":
		if err := s.store.Withdraw(ctx, d.ID, now); err != nil {
			log.Printf("ALERT withdraw: %v", err)
		}
		s.fail(w, http.StatusGone, "key_removed", "")
	case a.Status == http.StatusBadRequest && a.Reason == "BadDeviceToken":
		if err := s.store.MarkBroken(ctx, d.ID); err != nil {
			log.Printf("ALERT mark broken: %v", err)
		}
		s.fail(w, http.StatusNotFound, "device_unavailable", "")
	case a.Status == http.StatusTooManyRequests:
		s.tooMany(w, time.Minute)
	case a.Status == http.StatusForbidden && a.Reason == "InvalidProviderToken":
		log.Printf("ALERT APNs refuses the key (InvalidProviderToken): every push fails")
		s.fail(w, http.StatusServiceUnavailable, "apns_unavailable", "")
	default:
		// The relay's own fault (a payload, a collapse id, a topic), or APNs's: a person looks.
		log.Printf("ALERT APNs answered %d %s", a.Status, a.Reason)
		s.fail(w, http.StatusServiceUnavailable, "apns_unavailable", "")
	}
}

func (s *Server) tooMany(w http.ResponseWriter, wait time.Duration) {
	seconds := int(wait.Seconds()) + 1
	w.Header().Set("Retry-After", strconv.Itoa(seconds))
	s.fail(w, http.StatusTooManyRequests, "too_many", "")
}

func (s *Server) internal(w http.ResponseWriter, what string, err error) {
	log.Printf("ALERT %s: %v", what, err)
	s.fail(w, http.StatusInternalServerError, "internal", "")
}

// address is the client's address, from the proxy's header, else the connection's; used only to
// count registrations, in memory.
func (s *Server) address(r *http.Request) string {
	if a := strings.TrimSpace(r.Header.Get(s.AddressHeader)); a != "" {
		return a
	}
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	return host
}
