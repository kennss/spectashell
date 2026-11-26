// keepertest.go
// Author: Kennt Kim
// Created: 2026-11-07 · Last updated: 2026-11-26
//
// Purpose: the keeper program for tests (install, bus, keeperprogram), built for this machine and
// packed as the app carries it for a host (install.Package): a Linux binary gzipped, a Mac app
// bundle, spectashell-keeper.app, in a gzipped tar (Docs/design/02-CONNECTIONS.md §1); and as the
// Mac app carries it for its own shells (Helpers).
//
// Notes:
// - For tests only. The bundle is the shape engine/scripts/build-keeper.sh makes, signed ad hoc:
//   it runs, and its signature covers its Info.plist as the app's does.

//go:build unix

package keepertest

import (
	"archive/tar"
	"compress/gzip"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"testing"
)

// System is this machine's, as the keepers are named: "darwin-arm64", "linux-amd64"…
const System = runtime.GOOS + "-" + runtime.GOARCH

// Program is the keeper program for this machine, built as build into a folder of the test's.
func Program(t testing.TB, build string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "spectashell-keeper")
	cmd := exec.Command("go", "build", "-ldflags", "-X main.build="+build, "-o", p,
		"github.com/kennss/spectashell-keeper/cmd/spectashell-keeper")
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("build: %v\n%s", err, out)
	}
	return p
}

// Keepers is a folder of the app's keepers holding this machine's, built as build, packed as the
// app carries it: what the core installs from.
func Keepers(t testing.TB, build string) string {
	t.Helper()
	program := Program(t, build)
	dir := t.TempDir()
	if runtime.GOOS == "darwin" {
		packBundle(t, program, filepath.Join(dir, "spectashell-keeper-"+System+".app.tar.gz"))
	} else {
		packBinary(t, program, filepath.Join(dir, "spectashell-keeper-"+System+".gz"))
	}
	return dir
}

func packBinary(t testing.TB, program, to string) {
	raw, err := os.ReadFile(program)
	if err != nil {
		t.Fatal(err)
	}
	f, err := os.Create(to)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	zw := gzip.NewWriter(f)
	if _, err := zw.Write(raw); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
}

const infoPlist = `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>ai.calidalab.sdterm.keeper</string>
	<key>CFBundleName</key><string>SpectaShell Keeper</string>
	<key>CFBundleExecutable</key><string>spectashell-keeper</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>LSBackgroundOnly</key><true/>
</dict>
</plist>
`

// Helpers is the keeper program built as build, as the Mac app carries it for its local shells:
// Contents/Helpers/spectashell-keeper, a link to the executable of spectashell-keeper.app beside
// it. Elsewhere it is the binary alone.
func Helpers(t testing.TB, build string) string {
	t.Helper()
	program := Program(t, build)
	if runtime.GOOS != "darwin" {
		return program
	}
	helpers := t.TempDir()
	makeBundle(t, program, filepath.Join(helpers, "spectashell-keeper.app"))
	link := filepath.Join(helpers, "spectashell-keeper")
	if err := os.Symlink("spectashell-keeper.app/Contents/MacOS/spectashell-keeper", link); err != nil {
		t.Fatal(err)
	}
	return link
}

// makeBundle makes app, spectashell-keeper.app with program as its executable, signed ad hoc.
func makeBundle(t testing.TB, program, app string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Join(app, "Contents", "MacOS"), 0o755); err != nil {
		t.Fatal(err)
	}
	raw, err := os.ReadFile(program)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(app, "Contents", "MacOS", "spectashell-keeper"), raw, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(app, "Contents", "Info.plist"), []byte(infoPlist), 0o644); err != nil {
		t.Fatal(err)
	}
	if out, err := exec.Command("codesign", "--force", "--sign", "-", app).CombinedOutput(); err != nil {
		t.Fatalf("codesign: %v\n%s", err, out)
	}
}

func packBundle(t testing.TB, program, to string) {
	root := t.TempDir()
	app := filepath.Join(root, "spectashell-keeper.app")
	makeBundle(t, program, app)
	f, err := os.Create(to)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	zw := gzip.NewWriter(f)
	tw := tar.NewWriter(zw)
	err = filepath.WalkDir(app, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		info, err := d.Info()
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(root, path)
		if err != nil {
			return err
		}
		h, err := tar.FileInfoHeader(info, "")
		if err != nil {
			return err
		}
		h.Name = filepath.ToSlash(rel)
		if d.IsDir() {
			h.Name += "/"
		}
		if err := tw.WriteHeader(h); err != nil {
			return err
		}
		if d.IsDir() {
			return nil
		}
		b, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		_, err = tw.Write(b)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := tw.Close(); err != nil {
		t.Fatal(err)
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
}
