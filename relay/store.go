// store.go
// Author: Kennt Kim
// Created: 2026-10-30 · Last updated: 2026-10-30
//
// Purpose: what the push relay keeps (Docs/design/08-PUSH.md §5.1, §7.1): each device's
// registration — its APNs token and environment, its management and withdrawal keys, whether it
// proved its token yet — its hosts' public keys, and the tombstones of keys removed, so a host is
// told 410 only for a key that was deleted and 404 for one the relay never knew. Never a
// notification, a host's name or an address.
//
// Notes:
// - bbolt (go.etcd.io/bbolt, MIT, pure Go, one file), not SQLite: modernc.org/sqlite brought 246
//   packages, among them one under MPL in its library's tests, for a few rows per device; bbolt
//   brings golang.org/x/sys alone. Every change is one transaction.
// - Buckets: devices (id → JSON), keys (key id → JSON), device_keys (device id NUL key id → empty),
//   tombstones (key id → Unix seconds), meta. A sweep reads every device, which at the relay's
//   size an hourly sweep can.
// - A token is unique among active registrations: activating one withdraws any other with the same
//   token (a reinstall), tombstoning its keys (08-PUSH.md §3.1).

package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"time"

	bolt "go.etcd.io/bbolt"
)

// Device is a registration.
type Device struct {
	ID          string `json:"id"`
	Token       string `json:"token"`
	Environment string `json:"environment"` // "production" or "sandbox"
	Management  []byte `json:"management"`  // Ed25519 public key
	Withdrawal  []byte `json:"withdrawal"`  // Ed25519 public key
	Challenge   string `json:"challenge"`   // while not yet active
	Active      bool   `json:"active"`
	Broken      bool   `json:"broken"`   // APNs answered BadDeviceToken: the app registers again
	TokenAt     int64  `json:"token_at"` // when the token was last given
	SeenAt      int64  `json:"seen_at"`  // when the device last refreshed or opened a notification
	CreatedAt   int64  `json:"created_at"`
}

// HostKey is a host's public key under a device.
type HostKey struct {
	KeyID    string `json:"key_id"`
	DeviceID string `json:"device_id"`
	Public   []byte `json:"public"`
}

var (
	errNotFound   = errors.New("not found")
	errKeyTaken   = errors.New("key taken")
	errTombstoned = errors.New("tombstoned")
)

var (
	bDevices    = []byte("devices")
	bKeys       = []byte("keys")
	bDeviceKeys = []byte("device_keys")
	bTombstones = []byte("tombstones")
	bMeta       = []byte("meta")
)

// Store is the relay's database.
type Store struct {
	db *bolt.DB
}

// OpenStore opens (making if needed) the database at path.
func OpenStore(path string) (*Store, error) {
	db, err := bolt.Open(path, 0o600, &bolt.Options{Timeout: 5 * time.Second})
	if err != nil {
		return nil, err
	}
	err = db.Update(func(tx *bolt.Tx) error {
		for _, name := range [][]byte{bDevices, bKeys, bDeviceKeys, bTombstones, bMeta} {
			if _, err := tx.CreateBucketIfNotExists(name); err != nil {
				return err
			}
		}
		return nil
	})
	if err != nil {
		db.Close()
		return nil, err
	}
	return &Store{db: db}, nil
}

func (s *Store) Close() error { return s.db.Close() }

// Writable says whether the store takes a write now (/health).
func (s *Store) Writable(ctx context.Context) bool {
	return s.db.Update(func(tx *bolt.Tx) error {
		return tx.Bucket(bMeta).Put([]byte("health"), unix(time.Now().Unix()))
	}) == nil
}

// Backup writes a consistent copy of the database to path, for the nightly backup. Only the relay
// itself can: bbolt locks its file to the process that opened it.
func (s *Store) Backup(ctx context.Context, path string) error {
	return s.db.View(func(tx *bolt.Tx) error { return tx.CopyFile(path, 0o600) })
}

// AddDevice keeps a new registration, not yet active.
func (s *Store) AddDevice(ctx context.Context, d Device) error {
	d.Active, d.Broken = false, false
	return s.db.Update(func(tx *bolt.Tx) error { return putDevice(tx, d) })
}

// Device is the registration of id.
func (s *Store) Device(ctx context.Context, id string) (Device, error) {
	var d Device
	err := s.db.View(func(tx *bolt.Tx) error {
		var err error
		d, err = getDevice(tx, id)
		return err
	})
	return d, err
}

// Activate makes id active, its challenge met, and withdraws every other registration of its token.
func (s *Store) Activate(ctx context.Context, id string, now int64) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		d, err := getDevice(tx, id)
		if err != nil {
			return err
		}
		var others []string
		err = tx.Bucket(bDevices).ForEach(func(k, v []byte) error {
			var o Device
			if err := json.Unmarshal(v, &o); err != nil {
				return err
			}
			if o.Token == d.Token && o.ID != d.ID {
				others = append(others, o.ID)
			}
			return nil
		})
		if err != nil {
			return err
		}
		for _, other := range others {
			if err := withdraw(tx, other, now); err != nil {
				return err
			}
		}
		d.Active, d.Broken, d.Challenge, d.SeenAt = true, false, "", now
		return putDevice(tx, d)
	})
}

// Refresh records the device's token (a new one waits for a new challenge) and that it was seen.
func (s *Store) Refresh(ctx context.Context, id, token, environment, challenge string, now int64) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		d, err := getDevice(tx, id)
		if err != nil {
			return err
		}
		if d.Token != token || d.Environment != environment {
			if d.Token != token {
				d.TokenAt = now
			}
			d.Token, d.Environment, d.Challenge, d.Active = token, environment, challenge, false
		}
		d.SeenAt = now
		return putDevice(tx, d)
	})
}

// MarkBroken records APNs's BadDeviceToken: the device registers again (08-PUSH.md §5.2).
func (s *Store) MarkBroken(ctx context.Context, id string) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		d, err := getDevice(tx, id)
		if err != nil {
			return err
		}
		d.Broken = true
		return putDevice(tx, d)
	})
}

// Withdraw removes a registration with its hosts' keys, tombstoning them.
func (s *Store) Withdraw(ctx context.Context, id string, now int64) error {
	return s.db.Update(func(tx *bolt.Tx) error { return withdraw(tx, id, now) })
}

func withdraw(tx *bolt.Tx, id string, now int64) error {
	for _, keyID := range deviceKeys(tx, id) {
		if err := removeKey(tx, id, keyID, now); err != nil {
			return err
		}
	}
	return tx.Bucket(bDevices).Delete([]byte(id))
}

// AddKey keeps a host's public key under a device; the same key again changes nothing. A key id of
// another device's, or tombstoned, is refused.
func (s *Store) AddKey(ctx context.Context, k HostKey, now int64) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		if v := tx.Bucket(bKeys).Get([]byte(k.KeyID)); v != nil {
			var have HostKey
			if err := json.Unmarshal(v, &have); err != nil {
				return err
			}
			if have.DeviceID == k.DeviceID {
				return nil
			}
			return errKeyTaken
		}
		if tx.Bucket(bTombstones).Get([]byte(k.KeyID)) != nil {
			return errKeyTaken
		}
		b, err := json.Marshal(k)
		if err != nil {
			return err
		}
		if err := tx.Bucket(bKeys).Put([]byte(k.KeyID), b); err != nil {
			return err
		}
		return tx.Bucket(bDeviceKeys).Put(deviceKey(k.DeviceID, k.KeyID), nil)
	})
}

// RemoveKey deletes a device's host key, tombstoning it.
func (s *Store) RemoveKey(ctx context.Context, deviceID, keyID string, now int64) error {
	return s.db.Update(func(tx *bolt.Tx) error {
		if tx.Bucket(bDeviceKeys).Get(deviceKey(deviceID, keyID)) == nil {
			return errNotFound
		}
		return removeKey(tx, deviceID, keyID, now)
	})
}

func removeKey(tx *bolt.Tx, deviceID, keyID string, now int64) error {
	if err := tx.Bucket(bKeys).Delete([]byte(keyID)); err != nil {
		return err
	}
	if err := tx.Bucket(bDeviceKeys).Delete(deviceKey(deviceID, keyID)); err != nil {
		return err
	}
	return tx.Bucket(bTombstones).Put([]byte(keyID), unix(now))
}

// Key is the host key of keyID with its device; errNotFound when unknown, errTombstoned when deleted.
func (s *Store) Key(ctx context.Context, keyID string) (HostKey, Device, error) {
	var k HostKey
	var d Device
	err := s.db.View(func(tx *bolt.Tx) error {
		v := tx.Bucket(bKeys).Get([]byte(keyID))
		if v == nil {
			if tx.Bucket(bTombstones).Get([]byte(keyID)) != nil {
				return errTombstoned
			}
			return errNotFound
		}
		if err := json.Unmarshal(v, &k); err != nil {
			return err
		}
		var err error
		d, err = getDevice(tx, k.DeviceID)
		return err
	})
	return k, d, err
}

// Keys are a device's hosts' key ids, in order.
func (s *Store) Keys(ctx context.Context, deviceID string) ([]string, error) {
	var ids []string
	err := s.db.View(func(tx *bolt.Tx) error {
		ids = deviceKeys(tx, deviceID)
		return nil
	})
	if ids == nil {
		ids = []string{}
	}
	return ids, err
}

// Sweep withdraws registrations unseen since `stale`, and those waiting for their challenge since
// `pending` (a new one, or one whose token changed and was not proven again), and forgets tombstones
// older than `forget` (08-PUSH.md §5.4). It says how many registrations went.
func (s *Store) Sweep(ctx context.Context, now, stale, pending, forget int64) (int, error) {
	var gone int
	err := s.db.Update(func(tx *bolt.Tx) error {
		var ids []string
		err := tx.Bucket(bDevices).ForEach(func(k, v []byte) error {
			var d Device
			if err := json.Unmarshal(v, &d); err != nil {
				return err
			}
			if (d.Active && d.SeenAt < stale) || (!d.Active && d.SeenAt < pending) {
				ids = append(ids, d.ID)
			}
			return nil
		})
		if err != nil {
			return err
		}
		for _, id := range ids {
			if err := withdraw(tx, id, now); err != nil {
				return err
			}
		}
		gone = len(ids)
		var old [][]byte
		err = tx.Bucket(bTombstones).ForEach(func(k, v []byte) error {
			if len(v) == 8 && int64(binary.BigEndian.Uint64(v)) < forget {
				old = append(old, bytes.Clone(k))
			}
			return nil
		})
		if err != nil {
			return err
		}
		for _, k := range old {
			if err := tx.Bucket(bTombstones).Delete(k); err != nil {
				return err
			}
		}
		return nil
	})
	return gone, err
}

func getDevice(tx *bolt.Tx, id string) (Device, error) {
	var d Device
	v := tx.Bucket(bDevices).Get([]byte(id))
	if v == nil {
		return d, errNotFound
	}
	return d, json.Unmarshal(v, &d)
}

func putDevice(tx *bolt.Tx, d Device) error {
	b, err := json.Marshal(d)
	if err != nil {
		return err
	}
	return tx.Bucket(bDevices).Put([]byte(d.ID), b)
}

func deviceKey(deviceID, keyID string) []byte { return []byte(deviceID + "\x00" + keyID) }

func deviceKeys(tx *bolt.Tx, deviceID string) []string {
	var ids []string
	prefix := []byte(deviceID + "\x00")
	c := tx.Bucket(bDeviceKeys).Cursor()
	for k, _ := c.Seek(prefix); k != nil && bytes.HasPrefix(k, prefix); k, _ = c.Next() {
		ids = append(ids, string(k[len(prefix):]))
	}
	return ids
}

func unix(t int64) []byte {
	b := make([]byte, 8)
	binary.BigEndian.PutUint64(b, uint64(t))
	return b
}
