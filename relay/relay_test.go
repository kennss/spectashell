// relay_test.go
// Author: Kennt Kim
// Created: 2026-10-30 · Last updated: 2026-10-30
//
// Purpose: the push relay end to end (Docs/design/08-PUSH.md §3.1, §5), against an APNs of the
// test's own over HTTP/2 and TLS: a device registers and proves its token, adds a host's key, and a
// host's push reaches APNs as designed — the relay's own topic, the key that signed, the sealed
// bytes, a collapse id of 64 characters; what is refused (a signature for another request, a time
// outside the window, a nonce again, an unknown or repeated key in a body); 404 for a key never
// known and 410 only for one deleted; APNs's answers acted on; the withdrawal key's one power; a
// reinstall replacing the registration; the limits, with room for a permission request.

package main

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	push "github.com/kennss/spectashell-keeper/host/pushwire"
)

// fakeAPNs answers as APNs would, by token, and keeps what it was sent.
type fakeAPNs struct {
	mu      sync.Mutex
	sent    []sentPush
	answers map[string]Answer // by token; 200 when absent
	server  *httptest.Server
}

type sentPush struct {
	Token   string
	Header  http.Header
	Payload map[string]any
}

func newFakeAPNs(t *testing.T) *fakeAPNs {
	f := &fakeAPNs{answers: map[string]Answer{}}
	f.server = httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.ProtoMajor != 2 {
			t.Errorf("APNs reached over HTTP/%d", r.ProtoMajor)
		}
		body, _ := io.ReadAll(r.Body)
		var payload map[string]any
		_ = json.Unmarshal(body, &payload)
		token := strings.TrimPrefix(r.URL.Path, "/3/device/")
		f.mu.Lock()
		f.sent = append(f.sent, sentPush{Token: token, Header: r.Header.Clone(), Payload: payload})
		answer, ok := f.answers[token]
		f.mu.Unlock()
		if !ok || answer.Status == 200 {
			w.WriteHeader(http.StatusOK)
			return
		}
		w.WriteHeader(answer.Status)
		_ = json.NewEncoder(w).Encode(map[string]any{"reason": answer.Reason, "timestamp": answer.Timestamp})
	}))
	f.server.EnableHTTP2 = true
	f.server.StartTLS()
	t.Cleanup(f.server.Close)
	return f
}

// answer sets how APNs answers token; Answer{} for 200.
func (f *fakeAPNs) answer(token string, a Answer) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if a.Status == 0 {
		delete(f.answers, token)
		return
	}
	f.answers[token] = a
}

func (f *fakeAPNs) last() sentPush {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.sent[len(f.sent)-1]
}

func (f *fakeAPNs) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.sent)
}

// relay is a relay on a test server, its clock the test's.
type relay struct {
	t      *testing.T
	apns   *fakeAPNs
	server *Server
	http   *httptest.Server
	clock  time.Time
}

func newRelay(t *testing.T) *relay {
	f := newFakeAPNs(t)
	store, err := OpenStore(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	roots := x509.NewCertPool()
	roots.AddCert(f.server.Certificate())
	counters := NewCounters()
	apns := NewAPNs(APNsConfig{KeyID: "KEY", TeamID: "TEAM", Key: key, Topic: "ai.calidalab.sdterm",
		Hosts: map[string]string{Production: f.server.URL, Sandbox: f.server.URL}, RootCAs: roots}, counters)
	r := &relay{t: t, apns: f, clock: time.Unix(1793342805, 0)}
	r.server = NewServer(store, apns, counters)
	r.server.now = func() time.Time { return r.clock }
	r.server.started = r.clock.Add(-time.Hour)
	r.server.retryPause = time.Millisecond
	r.http = httptest.NewServer(r.server.Handler())
	t.Cleanup(r.http.Close)
	return r
}

// call sends a signed request; key nil sends none.
func (r *relay) call(method, path string, key ed25519.PrivateKey, body any, headers ...string) (*http.Response, map[string]any) {
	var raw []byte
	if body != nil {
		raw, _ = json.Marshal(body)
	}
	return r.raw(method, path, key, raw, strconv.FormatInt(r.clock.Unix(), 10), nonce(), headers...)
}

func (r *relay) raw(method, path string, key ed25519.PrivateKey, body []byte, ts, n string, headers ...string) (*http.Response, map[string]any) {
	req, _ := http.NewRequest(method, r.http.URL+path, bytes.NewReader(body))
	req.Header.Set(push.TimeHeader, ts)
	req.Header.Set(push.NonceHeader, n)
	if key != nil {
		sig := push.Sign(key, push.Signed{Method: method, Path: path, Time: ts, Nonce: n}, body)
		req.Header.Set(push.SignatureHeader, base64.StdEncoding.EncodeToString(sig))
	}
	for i := 0; i+1 < len(headers); i += 2 {
		req.Header.Set(headers[i], headers[i+1])
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		r.t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(resp.Body).Decode(&out)
	if resp.Header.Get(push.ServerTime) == "" {
		r.t.Errorf("%s %s: no server time", method, path)
	}
	return resp, out
}

func nonce() string {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	return base64.StdEncoding.EncodeToString(b)
}

func b64(b []byte) string { return base64.StdEncoding.EncodeToString(b) }

// device is a registered, active device.
type device struct {
	id                     string
	token                  string
	management, withdrawal ed25519.PrivateKey
}

func (r *relay) register(token string) device {
	r.t.Helper()
	mpub, mkey, _ := ed25519.GenerateKey(rand.Reader)
	wpub, wkey, _ := ed25519.GenerateKey(rand.Reader)
	resp, out := r.call("POST", "/v1/devices", mkey, map[string]string{"token": token, "environment": Production,
		"management": b64(mpub), "withdrawal": b64(wpub)})
	if resp.StatusCode != http.StatusCreated {
		r.t.Fatalf("register: %d %v", resp.StatusCode, out)
	}
	d := device{id: out["device_id"].(string), token: token, management: mkey, withdrawal: wkey}
	challenge := r.apns.last()
	if challenge.Header.Get("apns-push-type") != "background" || challenge.Token != token {
		r.t.Fatalf("challenge: %+v", challenge)
	}
	resp, out = r.call("POST", "/v1/devices/"+d.id+"/activate", mkey,
		map[string]string{"challenge": challenge.Payload["challenge"].(string)})
	if resp.StatusCode != http.StatusNoContent {
		r.t.Fatalf("activate: %d %v", resp.StatusCode, out)
	}
	return d
}

// host is a host's key, added to a device.
type host struct {
	keyID string
	key   ed25519.PrivateKey
	seal  *ecdh.PrivateKey
}

func (r *relay) addHost(d device) host {
	r.t.Helper()
	pub, key, _ := ed25519.GenerateKey(rand.Reader)
	seal, _ := ecdh.X25519().GenerateKey(rand.Reader)
	h := host{keyID: push.KeyID(pub), key: key, seal: seal}
	resp, out := r.call("PUT", "/v1/devices/"+d.id+"/keys/"+h.keyID, d.management, map[string]string{"public": b64(pub)})
	if resp.StatusCode != http.StatusNoContent {
		r.t.Fatalf("add key: %d %v", resp.StatusCode, out)
	}
	return h
}

func (r *relay) push(h host, interruption string) (*http.Response, map[string]any) {
	r.t.Helper()
	tag, _ := push.Tag(h.key, "keeper-1")
	sealed, err := push.Seal(h.seal.PublicKey().Bytes(), h.keyID, push.Notification{V: 1, HostRef: "h", Keeper: "keeper-1",
		State: "blocked", Kind: "permission", At: r.clock.Unix()})
	if err != nil {
		r.t.Fatal(err)
	}
	return r.call("POST", "/v1/push", h.key, push.PushRequest{KeyID: h.keyID, Tag: tag, Urgent: true,
		Interruption: interruption, Sealed: b64(sealed)}, push.KeyHeader, h.keyID)
}

const token1 = "aaaa000000000000000000000000000000000000000000000000000000000001"
const token2 = "aaaa000000000000000000000000000000000000000000000000000000000002"

func TestAHostsPushReachesTheDeviceAsDesigned(t *testing.T) {
	r := newRelay(t)
	d := r.register(token1)
	h := r.addHost(d)
	resp, out := r.push(h, push.TimeSensitive)
	if resp.StatusCode != http.StatusAccepted {
		t.Fatalf("push: %d %v", resp.StatusCode, out)
	}
	sent := r.apns.last()
	if sent.Token != token1 || sent.Header.Get("apns-topic") != "ai.calidalab.sdterm" ||
		sent.Header.Get("apns-push-type") != "alert" || sent.Header.Get("apns-priority") != "10" ||
		len(sent.Header.Get("apns-collapse-id")) != 64 || !strings.HasPrefix(sent.Header.Get("authorization"), "bearer ") {
		t.Fatalf("APNs request: %v", sent.Header)
	}
	aps := sent.Payload["aps"].(map[string]any)
	if aps["mutable-content"] != 1.0 || aps["interruption-level"] != push.TimeSensitive || sent.Payload["k"] != h.keyID {
		t.Fatalf("payload: %v", sent.Payload)
	}
	// The device opens what the host sealed, with its key for that host.
	raw, _ := base64.StdEncoding.DecodeString(sent.Payload["s"].(string))
	n, err := push.Open(h.seal, h.keyID, raw)
	if err != nil || n.State != "blocked" || n.Keeper != "keeper-1" {
		t.Fatalf("opened %+v, %v", n, err)
	}
	// Its keys, as the device asks for them.
	resp, out = r.call("GET", "/v1/devices/"+d.id, d.management, nil)
	if resp.StatusCode != http.StatusOK || out["active"] != true || len(out["keys"].([]any)) != 1 {
		t.Fatalf("status: %d %v", resp.StatusCode, out)
	}
}

func TestWhatIsNotTheRequestsOwnIsRefused(t *testing.T) {
	r := newRelay(t)
	d := r.register(token1)
	h := r.addHost(d)
	tag, _ := push.Tag(h.key, "k")
	sealed, _ := push.Seal(h.seal.PublicKey().Bytes(), h.keyID, push.Notification{V: 1, Keeper: "k", State: "done", At: 1})
	body, _ := json.Marshal(push.PushRequest{KeyID: h.keyID, Tag: tag, Interruption: push.Active, Sealed: b64(sealed)})
	ts := strconv.FormatInt(r.clock.Unix(), 10)
	n := nonce()
	signedFor := func(method, path string) string {
		return b64(push.Sign(h.key, push.Signed{Method: method, Path: path, Time: ts, Nonce: n}, body))
	}
	send := func(path, sig, t2, n2 string, b []byte) int {
		req, _ := http.NewRequest("POST", r.http.URL+path, bytes.NewReader(b))
		req.Header.Set(push.TimeHeader, t2)
		req.Header.Set(push.NonceHeader, n2)
		req.Header.Set(push.SignatureHeader, sig)
		req.Header.Set(push.KeyHeader, h.keyID)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	if code := send("/v1/push", signedFor("PUT", "/v1/push"), ts, n, body); code != http.StatusUnauthorized {
		t.Fatalf("a signature for another method: %d", code)
	}
	old := strconv.FormatInt(r.clock.Add(-10*time.Minute).Unix(), 10)
	if code := send("/v1/push", signedFor("POST", "/v1/push"), old, n, body); code != http.StatusUnauthorized {
		t.Fatalf("a time outside the window: %d", code)
	}
	if code := send("/v1/push", signedFor("POST", "/v1/push"), ts, n, body); code != http.StatusAccepted {
		t.Fatalf("the request itself: %d", code)
	}
	if code := send("/v1/push", signedFor("POST", "/v1/push"), ts, n, body); code != http.StatusUnauthorized {
		t.Fatalf("the same nonce again: %d", code)
	}
	for _, bad := range []string{
		strings.Replace(string(body), `"tag"`, `"topic":"com.snowchat.snowchat","tag"`, 1), // unknown key
		strings.Replace(string(body), `"tag"`, `"urgent":true,"tag"`, 1),                   // a key twice
	} {
		n = nonce()
		sig := b64(push.Sign(h.key, push.Signed{Method: "POST", Path: "/v1/push", Time: ts, Nonce: n}, []byte(bad)))
		if code := send("/v1/push", sig, ts, n, []byte(bad)); code != http.StatusBadRequest {
			t.Fatalf("%s: %d", bad, code)
		}
	}
	// A time from before the relay started: its nonces are no longer known.
	early := strconv.FormatInt(r.server.started.Unix()-60, 10)
	r.clock = r.server.started.Add(time.Minute)
	n = nonce()
	sig := b64(push.Sign(h.key, push.Signed{Method: "POST", Path: "/v1/push", Time: early, Nonce: n}, body))
	if code := send("/v1/push", sig, early, n, body); code != http.StatusUnauthorized {
		t.Fatalf("a time before the start: %d", code)
	}
}

func TestOnlyADeletedKeyIsGone(t *testing.T) {
	r := newRelay(t)
	d := r.register(token1)
	h := r.addHost(d)
	_, key, _ := ed25519.GenerateKey(rand.Reader)
	stranger := host{keyID: "00000000000000000000000000000000", key: key, seal: h.seal}
	if resp, _ := r.push(stranger, push.Active); resp.StatusCode != http.StatusNotFound {
		t.Fatalf("a key never known: %d, want 404", resp.StatusCode)
	}
	resp, _ := r.call("DELETE", "/v1/devices/"+d.id+"/keys/"+h.keyID, d.management, nil)
	if resp.StatusCode != http.StatusNoContent {
		t.Fatalf("remove key: %d", resp.StatusCode)
	}
	if resp, _ := r.push(h, push.Active); resp.StatusCode != http.StatusGone {
		t.Fatalf("a key removed: %d, want 410", resp.StatusCode)
	}
	// A key removed never comes back, even signed by the device.
	pub := h.key.Public().(ed25519.PublicKey)
	if resp, _ := r.call("PUT", "/v1/devices/"+d.id+"/keys/"+h.keyID, d.management, map[string]string{"public": b64(pub)}); resp.StatusCode != http.StatusConflict {
		t.Fatalf("a removed key added again: %d", resp.StatusCode)
	}
}

func TestTheWithdrawalKeyOnlyWithdraws(t *testing.T) {
	r := newRelay(t)
	d := r.register(token1)
	h := r.addHost(d)
	pub, _, _ := ed25519.GenerateKey(rand.Reader)
	if resp, _ := r.call("PUT", "/v1/devices/"+d.id+"/keys/"+push.KeyID(pub), d.withdrawal, map[string]string{"public": b64(pub)}); resp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("the withdrawal key added a host: %d", resp.StatusCode)
	}
	if resp, _ := r.call("DELETE", "/v1/devices/"+d.id, d.withdrawal, nil); resp.StatusCode != http.StatusNoContent {
		t.Fatalf("withdraw: %d", resp.StatusCode)
	}
	if resp, _ := r.push(h, push.Active); resp.StatusCode != http.StatusGone {
		t.Fatalf("a withdrawn device's host: %d, want 410", resp.StatusCode)
	}
}

func TestARegistrationProvesItsToken(t *testing.T) {
	r := newRelay(t)
	r.apns.answer(token2, Answer{Status: 400, Reason: "BadDeviceToken"})
	mpub, mkey, _ := ed25519.GenerateKey(rand.Reader)
	wpub, _, _ := ed25519.GenerateKey(rand.Reader)
	resp, out := r.call("POST", "/v1/devices", mkey, map[string]string{"token": token2, "environment": Sandbox,
		"management": b64(mpub), "withdrawal": b64(wpub)})
	if resp.StatusCode != http.StatusUnprocessableEntity || out["message"] != "BadDeviceToken" {
		t.Fatalf("a token APNs refuses: %d %v", resp.StatusCode, out)
	}
	// A registration whose challenge was not returned adds no host.
	r.apns.answer(token2, Answer{})
	resp, out = r.call("POST", "/v1/devices", mkey, map[string]string{"token": token2, "environment": Production,
		"management": b64(mpub), "withdrawal": b64(wpub)})
	id := out["device_id"].(string)
	hpub, _, _ := ed25519.GenerateKey(rand.Reader)
	if resp, _ := r.call("PUT", "/v1/devices/"+id+"/keys/"+push.KeyID(hpub), mkey, map[string]string{"public": b64(hpub)}); resp.StatusCode != http.StatusConflict {
		t.Fatalf("a host added before the challenge: %d", resp.StatusCode)
	}
	if resp, _ := r.call("POST", "/v1/devices/"+id+"/activate", mkey, map[string]string{"challenge": "guess"}); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("a wrong challenge: %d", resp.StatusCode)
	}
}

func TestAReinstallReplacesTheRegistration(t *testing.T) {
	r := newRelay(t)
	first := r.register(token1)
	h := r.addHost(first)
	second := r.register(token1)
	if resp, _ := r.push(h, push.Active); resp.StatusCode != http.StatusGone {
		t.Fatalf("the first registration's host: %d, want 410", resp.StatusCode)
	}
	if resp, _ := r.call("GET", "/v1/devices/"+second.id, second.management, nil); resp.StatusCode != http.StatusOK {
		t.Fatalf("the second registration: %d", resp.StatusCode)
	}
}

func TestAPNsAnswersAreActedOn(t *testing.T) {
	r := newRelay(t)
	d := r.register(token1)
	h := r.addHost(d)
	// The wrong environment: the device is told to register again; nothing is deleted.
	r.apns.answer(token1, Answer{Status: 400, Reason: "BadDeviceToken"})
	if resp, out := r.push(h, push.Active); resp.StatusCode != http.StatusNotFound || out["code"] != "device_unavailable" {
		t.Fatalf("BadDeviceToken: %d %v", resp.StatusCode, out)
	}
	if _, out := r.call("GET", "/v1/devices/"+d.id, d.management, nil); out["broken"] != true {
		t.Fatalf("not marked broken: %v", out)
	}
	// The app gone from the device, after the token was given: withdrawn.
	r2 := newRelay(t)
	d2 := r2.register(token2)
	h2 := r2.addHost(d2)
	r2.apns.answer(token2, Answer{Status: 410, Reason: "Unregistered", Timestamp: r2.clock.Add(time.Minute).UnixMilli()})
	if resp, _ := r2.push(h2, push.Active); resp.StatusCode != http.StatusGone {
		t.Fatalf("Unregistered: %d", resp.StatusCode)
	}
	if resp, _ := r2.call("GET", "/v1/devices/"+d2.id, d2.management, nil); resp.StatusCode != http.StatusNotFound {
		t.Fatalf("still registered: %d", resp.StatusCode)
	}
	// Apple's trouble: tried again, then 503 for the host to try later.
	r3 := newRelay(t)
	d3 := r3.register(token1)
	h3 := r3.addHost(d3)
	before := r3.apns.count()
	r3.apns.answer(token1, Answer{Status: 503, Reason: "ServiceUnavailable"})
	if resp, _ := r3.push(h3, push.Active); resp.StatusCode != http.StatusServiceUnavailable || r3.apns.count()-before != 3 {
		t.Fatalf("503: %d after %d tries", resp.StatusCode, r3.apns.count()-before)
	}
}

func TestLimitsLeaveRoomForAPermissionRequest(t *testing.T) {
	r := newRelay(t)
	d := r.register(token1)
	h := r.addHost(d)
	sent := 0
	for i := 0; i < 15; i++ {
		if resp, _ := r.push(h, push.Active); resp.StatusCode == http.StatusAccepted {
			sent++
		} else if resp.StatusCode != http.StatusTooManyRequests || resp.Header.Get("Retry-After") == "" {
			t.Fatalf("push %d: %d", i, resp.StatusCode)
		}
	}
	if sent != 10 {
		t.Fatalf("%d sent at once, want the burst of 10", sent)
	}
	if resp, _ := r.push(h, push.TimeSensitive); resp.StatusCode != http.StatusAccepted {
		t.Fatalf("a permission request past the limit: %d", resp.StatusCode)
	}
}

func TestTheStoreBacksUpAndSweeps(t *testing.T) {
	r := newRelay(t)
	d := r.register(token1)
	h := r.addHost(d)
	r.server.Backups = filepath.Join(t.TempDir(), "backups")
	for day := 0; day < 9; day++ {
		if err := r.server.backup(context.Background(), r.clock.Add(time.Duration(day)*24*time.Hour)); err != nil {
			t.Fatal(err)
		}
	}
	if copies, _ := filepath.Glob(filepath.Join(r.server.Backups, "relay-*.db")); len(copies) != 7 {
		t.Fatalf("%d copies kept, want 7", len(copies))
	}
	now := r.clock.Unix()
	if gone, err := r.server.store.Sweep(context.Background(), now, now+1, now-3600, now-1); err != nil || gone != 1 {
		t.Fatalf("sweep: %d, %v", gone, err)
	}
	if resp, _ := r.push(h, push.Active); resp.StatusCode != http.StatusGone {
		t.Fatalf("a swept device's host: %d", resp.StatusCode)
	}
}
