// jail_test.go
// Author: Kennt Kim
// Created: 2026-11-01 · Last updated: 2026-11-01
//
// Purpose: the demo host's SFTP fence (jail.go) keeps the client in the demo home and the demo's own
// root: no path, however written, reaches anything else of this Mac.

package main

import (
	"path/filepath"
	"testing"
)

func TestTheFenceMapsEveryPathIntoTheDemo(t *testing.T) {
	j := jail{root: "/tmp/site/root", home: "/Users/Shared/sam"}
	for in, want := range map[string]string{
		"/Users/Shared/sam":                "/Users/Shared/sam",
		"/Users/Shared/sam/aurora/a.txt":   "/Users/Shared/sam/aurora/a.txt",
		"/Volumes":                         filepath.FromSlash("/tmp/site/root/Volumes"),
		"/":                                "/tmp/site/root",
		"/Users/Shared/sam/../../../etc":   filepath.FromSlash("/tmp/site/root/etc"),
		"/Users/Shared/samuel":             filepath.FromSlash("/tmp/site/root/Users/Shared/samuel"),
		"../../Volumes/Macintosh HD":       filepath.FromSlash("/tmp/site/root/Volumes/Macintosh HD"),
		"/Users/Shared/sam/x/../../../../": "/tmp/site/root",
	} {
		if got := j.real(in); got != want {
			t.Errorf("real(%q) = %q, want %q", in, got, want)
		}
	}
}
