// folders_test.go
// Author: Kennt Kim
// Created: 2026-10-24 · Last updated: 2026-12-13
//
// Purpose: the file manager's messages (folders.go, lookups.go) against the test server:
// ListFolder connects by itself, asking of no terminal, and lists a folder, then says unchanged
// until it changes; FileOp makes a folder, moves files into it, and puts one in the Trash, asking
// nothing again, each change saying what each item became; Upload goes into a folder named; a name
// taken is asked about with NameTaken and answered, or the change stopped while it waits; Get Info
// counts a folder; a search streams what it found; the places and a thumbnail are answered; this
// device's own files are listed, and items copied from a host to them say how far they are, a
// move between the two refused. (The work itself: core/internal/files' tests.)

//go:build unix

package bus

import (
	"crypto/sha256"
	"os"
	"path/filepath"
	"strings"
	"testing"

	cpb "github.com/kennss/spectashell/core/gen/sdterm/core/v1"
	"github.com/kennss/spectashell/core/internal/sshtest"
)

func (a *app) folder(id uint64) *cpb.Folder {
	a.t.Helper()
	return a.find("Folder", func(m *cpb.CoreToApp) bool { return m.GetFolder().GetRequestId() == id }).GetFolder()
}

func (a *app) fileOpDone(id uint64) *cpb.FileOpDone {
	a.t.Helper()
	return a.find("FileOpDone", func(m *cpb.CoreToApp) bool {
		return m.GetFileOpDone().GetRequestId() == id
	}).GetFileOpDone()
}

func TestTheFileManagerSortsAHostsFiles(t *testing.T) {
	home := t.TempDir()
	box := (&sshtest.Server{Password: "pw", SFTP: true, Home: home}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	out := filepath.Join(home, "outputs")
	os.MkdirAll(out, 0o755)
	for _, name := range []string{"cat_001.png", "cat_002.png", "dog_001.png"} {
		os.WriteFile(filepath.Join(out, name), []byte(name), 0o644)
	}
	box1 := &cpb.Destination{Host: "box"}

	// Listed: it connects by itself, its questions asked of no terminal.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListFolder{ListFolder: &cpb.ListFolder{RequestId: 1,
		Destination: box1, Path: "~/outputs"}}})
	q := a.question(1, "the host key")
	if q.GetTerminalId() != 0 {
		t.Fatalf("asked in terminal %d's name", q.GetTerminalId())
	}
	a.answer(q.GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	listed := a.folder(1)
	if listed.GetError() != "" || listed.GetPath() != out || listed.GetHome() != home || len(listed.GetEntries()) != 3 {
		t.Fatalf("Folder = %v", listed)
	}
	// Asked again while unchanged, it lists nothing.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListFolder{ListFolder: &cpb.ListFolder{RequestId: 2,
		Destination: box1, Path: out, UnlessModified: listed.GetModified()}}})
	if again := a.folder(2); !again.GetUnchanged() || len(again.GetEntries()) != 0 {
		t.Fatalf("asked again: %v", again)
	}

	// Sorted: a folder made, the cats moved into it, the dog to the Trash.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FileOp{FileOp: &cpb.FileOp{RequestId: 3, Destination: box1,
		Kind: cpb.FileOp_KIND_NEW_FOLDER, Paths: []string{out}, Target: "cats"}}})
	if done := a.fileOpDone(3); done.GetError() != "" || done.GetChanges()[0].GetTo() != filepath.Join(out, "cats") {
		t.Fatalf("new folder: %v", done)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FileOp{FileOp: &cpb.FileOp{RequestId: 4, Destination: box1,
		Kind: cpb.FileOp_KIND_MOVE, Paths: []string{filepath.Join(out, "cat_001.png"), filepath.Join(out, "cat_002.png")},
		Target: filepath.Join(out, "cats")}}})
	if done := a.fileOpDone(4); done.GetError() != "" || len(done.GetChanges()) != 2 || !done.GetChanges()[0].GetMoved() ||
		done.GetChanges()[0].GetFrom() != filepath.Join(out, "cat_001.png") {
		t.Fatalf("move: %v", done)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FileOp{FileOp: &cpb.FileOp{RequestId: 5, Destination: box1,
		Kind: cpb.FileOp_KIND_TRASH, Paths: []string{filepath.Join(out, "dog_001.png")}}}})
	if done := a.fileOpDone(5); done.GetError() != "" || len(done.GetChanges()) != 1 {
		t.Fatalf("trash: %v", done)
	}
	if entries, _ := os.ReadDir(out); len(entries) != 1 || entries[0].Name() != "cats" {
		t.Fatalf("the folder holds %v", entries)
	}
	if n := a.countQuestions(); n != 3 {
		t.Fatalf("%d questions: the changes asked again", n)
	}

	// An upload into a folder named, over the same connection.
	local := filepath.Join(t.TempDir(), "new.png")
	os.WriteFile(local, []byte("png"), 0o644)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_Upload{Upload: &cpb.Upload{TransferId: 6, Destination: box1,
		LocalPath: local, Name: "new.png", Directory: "~/outputs/cats"}}})
	if end := a.transferEnd(6); end.GetState() != cpb.Transfer_STATE_DONE ||
		end.GetRemotePath() != filepath.Join(out, "cats", "new.png") {
		t.Fatalf("upload: %v", end)
	}
}

// boxWithFiles is a started core and an SFTP host "box" whose questions are answered, with the
// files named under its home.
func boxWithFiles(t *testing.T, names ...string) (*app, string, *cpb.Destination) {
	home := t.TempDir()
	box := (&sshtest.Server{Password: "pw", SFTP: true, Home: home}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.startWithSSH(box, wall)
	for _, name := range names {
		p := filepath.Join(home, name)
		os.MkdirAll(filepath.Dir(p), 0o755)
		os.WriteFile(p, []byte(name), 0o644)
	}
	d := &cpb.Destination{Host: "box"}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListFolder{ListFolder: &cpb.ListFolder{RequestId: 1, Destination: d}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	a.folder(1)
	return a, home, d
}

func (a *app) nameTaken(id uint64) *cpb.NameTaken {
	a.t.Helper()
	return a.find("NameTaken", func(m *cpb.CoreToApp) bool { return m.GetNameTaken().GetRequestId() == id }).GetNameTaken()
}

func TestANameTakenIsAskedOfTheAppAndAnswered(t *testing.T) {
	a, home, box := boxWithFiles(t, "new/a.png", "new/b.png", "old/a.png", "old/b.png")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FileOp{FileOp: &cpb.FileOp{RequestId: 7, Destination: box,
		Kind: cpb.FileOp_KIND_COPY, Paths: []string{"~/new/a.png", "~/new/b.png"}, Target: "~/old",
		Conflict: cpb.FileOp_CONFLICT_ASK}}})
	q := a.nameTaken(7)
	if q.GetIncoming().GetName() != "a.png" || q.GetExisting().GetDir() != filepath.Join(home, "old") || q.GetRemaining() != 1 {
		t.Fatalf("NameTaken = %v", q)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_AnswerNameTaken{AnswerNameTaken: &cpb.AnswerNameTaken{RequestId: 7,
		Choice: cpb.AnswerNameTaken_CHOICE_REPLACE, ForAll: true}}})
	done := a.fileOpDone(7)
	if done.GetError() != "" || len(done.GetChanges()) != 2 || done.GetChanges()[1].GetReplaced() == "" {
		t.Fatalf("FileOpDone = %v", done)
	}
	if b, _ := os.ReadFile(filepath.Join(home, "old", "b.png")); string(b) != "new/b.png" {
		t.Fatalf("b.png holds %q: the answer was not for all", b)
	}
	// A change waiting on its question is stopped by CancelFileOp.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FileOp{FileOp: &cpb.FileOp{RequestId: 8, Destination: box,
		Kind: cpb.FileOp_KIND_MOVE, Paths: []string{"~/new/a.png"}, Target: "~/old", Conflict: cpb.FileOp_CONFLICT_ASK}}})
	a.nameTaken(8)
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_CancelFileOp{CancelFileOp: &cpb.CancelFileOp{RequestId: 8}}})
	if done := a.fileOpDone(8); !done.GetCancelled() || len(done.GetChanges()) != 0 {
		t.Fatalf("stopped while asking: %v", done)
	}
	if _, err := os.Stat(filepath.Join(home, "new", "a.png")); err != nil {
		t.Fatal("the stopped move moved")
	}
}

func TestGetInfoSearchPlacesAndThumbnailsAreAnswered(t *testing.T) {
	a, home, box := boxWithFiles(t, "out/cat_1.png", "out/deep/cat_2.png", "out/dog.png", "ComfyUI/x")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_GetInfo{GetInfo: &cpb.GetInfo{RequestId: 10, Destination: box, Path: "~/out"}}})
	info := a.find("the counted Info", func(m *cpb.CoreToApp) bool {
		return m.GetInfo().GetRequestId() == 10 && m.GetInfo().GetDone()
	}).GetInfo()
	if info.GetError() != "" || !info.GetEntry().GetFolder() || info.GetItems() != 4 ||
		info.GetSize() != int64(len("out/cat_1.png")+len("out/deep/cat_2.png")+len("out/dog.png")) {
		t.Fatalf("Info = %v", info)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_SearchFiles{SearchFiles: &cpb.SearchFiles{RequestId: 11, Destination: box,
		Path: "~/out", Query: "CAT"}}})
	end := a.find("the search's end", func(m *cpb.CoreToApp) bool {
		return m.GetFound().GetRequestId() == 11 && m.GetFound().GetDone()
	}).GetFound()
	var found []string
	a.mu.Lock()
	for _, m := range a.messages {
		if m.GetFound().GetRequestId() == 11 {
			for _, e := range m.GetFound().GetEntries() {
				found = append(found, filepath.Join(e.GetDir(), e.GetName()))
			}
		}
	}
	a.mu.Unlock()
	if end.GetError() != "" || len(found) != 2 || end.GetSearched() != 2 {
		t.Fatalf("found %v, the end %v", found, end)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListPlaces{ListPlaces: &cpb.ListPlaces{RequestId: 12, Destination: box}}})
	places := a.find("Places", func(m *cpb.CoreToApp) bool { return m.GetPlaces().GetRequestId() == 12 }).GetPlaces()
	var names []string
	for _, p := range places.GetPlaces() {
		names = append(names, p.GetName())
	}
	if places.GetError() != "" || places.GetHome() != home || strings.Join(names, ",") != "Home,ComfyUI,Computer" ||
		places.GetTrash() == "" {
		t.Fatalf("Places = %v", places)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_MakeThumbnail{MakeThumbnail: &cpb.MakeThumbnail{RequestId: 13,
		Destination: box, Path: "~/out/dog.png", Pixels: 128}}})
	thumb := a.find("Thumbnail", func(m *cpb.CoreToApp) bool { return m.GetThumbnail().GetRequestId() == 13 }).GetThumbnail()
	// Not a picture really: a tool on this machine fails on it, and it is sent whole.
	if thumb.GetError() != "" || !thumb.GetWholeFile() || string(thumb.GetData()) != "out/dog.png" {
		t.Fatalf("Thumbnail = %v", thumb)
	}
}

func TestAFileIsReadForTheViewer(t *testing.T) {
	a, _, box := boxWithFiles(t, "logs/app.log", "bin/tool")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ReadFile{ReadFile: &cpb.ReadFile{RequestId: 20, Destination: box,
		Path: "~/logs/app.log", Offset: -4}}})
	got := a.find("FileText", func(m *cpb.CoreToApp) bool { return m.GetFileText().GetRequestId() == 20 }).GetFileText()
	// boxWithFiles writes each file's name into it: "logs/app.log", 12 bytes.
	if got.GetError() != "" || string(got.GetData()) != ".log" || got.GetOffset() != 8 || got.GetSize() != 12 || !got.GetText() {
		t.Fatalf("FileText = %v", got)
	}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ReadFile{ReadFile: &cpb.ReadFile{RequestId: 21, Destination: box,
		Path: "~/nothing"}}})
	if gone := a.find("FileText", func(m *cpb.CoreToApp) bool { return m.GetFileText().GetRequestId() == 21 }).GetFileText(); gone.GetError() == "" {
		t.Fatalf("a file not there: %v", gone)
	}
}

func TestAFileIsSavedFromTheViewerUnlessItChanged(t *testing.T) {
	a, home, box := boxWithFiles(t, "conf/app.yaml")
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ReadFile{ReadFile: &cpb.ReadFile{RequestId: 30, Destination: box,
		Path: "~/conf/app.yaml"}}})
	read := a.find("FileText", func(m *cpb.CoreToApp) bool { return m.GetFileText().GetRequestId() == 30 }).GetFileText()
	sum := sha256.Sum256(read.GetData())
	save := func(id uint64, digest []byte) *cpb.FileWritten {
		a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_WriteFile{WriteFile: &cpb.WriteFile{RequestId: id, Destination: box,
			Path: "~/conf/app.yaml", Data: []byte("port: 8080\n"), ExpectedSize: read.GetSize(),
			ExpectedModified: read.GetModified(), ExpectedDigest: digest}}})
		return a.find("FileWritten", func(m *cpb.CoreToApp) bool { return m.GetFileWritten().GetRequestId() == id }).GetFileWritten()
	}
	// Bytes other than those read: the file is taken to have changed.
	if other := save(31, make([]byte, 32)); !other.GetChanged() || other.GetError() != "" {
		t.Fatalf("FileWritten = %v", other)
	}
	if done := save(32, sum[:]); done.GetChanged() || done.GetError() != "" || done.GetSize() != 11 {
		t.Fatalf("FileWritten = %v", done)
	}
	if b, _ := os.ReadFile(filepath.Join(home, "conf", "app.yaml")); string(b) != "port: 8080\n" {
		t.Fatalf("the file holds %q", b)
	}
}

func TestItemsAreCopiedFromAHostToThisDeviceSayingHowFar(t *testing.T) {
	home := t.TempDir()
	box := (&sshtest.Server{Password: "pw", SFTP: true, Home: home}).Start(t)
	wall := (&sshtest.Server{Password: "pw"}).Start(t)
	a := newApp(t)
	a.deviceHome = t.TempDir()
	a.startWithSSH(box, wall)
	os.MkdirAll(filepath.Join(home, "models"), 0o755)
	os.WriteFile(filepath.Join(home, "models", "sd.safetensors"), []byte(strings.Repeat("w", 100_000)), 0o644)
	here := &cpb.Destination{ThisDevice: true}

	// This device's files are listed with no login.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_ListFolder{ListFolder: &cpb.ListFolder{RequestId: 1, Destination: here}}})
	if listed := a.folder(1); listed.GetError() != "" || listed.GetHome() != a.deviceHome || listed.GetPath() != a.deviceHome {
		t.Fatalf("the device's home: %v", listed)
	}

	// Copied from the host: it logs in by itself, as a listing would, and says how far.
	box1 := &cpb.Destination{Host: "box"}
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FileOp{FileOp: &cpb.FileOp{RequestId: 2, Destination: box1,
		Kind: cpb.FileOp_KIND_PLACE, Paths: []string{"~/models"}, Target: "~", To: here}}})
	a.answer(a.question(1, "the host key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: true}})
	a.answer(a.question(2, "the password").GetId(), &cpb.Answer{Kind: &cpb.Answer_Text{Text: "pw"}})
	a.answer(a.question(3, "the device key").GetId(), &cpb.Answer{Kind: &cpb.Answer_Yes{Yes: false}})
	done := a.fileOpDone(2)
	if done.GetError() != "" || len(done.GetChanges()) != 1 || done.GetChanges()[0].GetMoved() ||
		done.GetChanges()[0].GetTo() != filepath.Join(a.deviceHome, "models") {
		t.Fatalf("FileOpDone = %v", done)
	}
	last := a.find("FileOpProgress", func(m *cpb.CoreToApp) bool {
		p := m.GetFileOpProgress()
		return p.GetRequestId() == 2 && p.GetDoneBytes() == p.GetTotalBytes()
	}).GetFileOpProgress()
	if last.GetTotalBytes() != 100_000 || last.GetName() != "models" {
		t.Fatalf("the last progress: %v", last)
	}
	if b, _ := os.ReadFile(filepath.Join(a.deviceHome, "models", "sd.safetensors")); len(b) != 100_000 {
		t.Fatalf("the copy holds %d bytes", len(b))
	}
	if _, err := os.Stat(filepath.Join(home, "models")); err != nil {
		t.Fatal("the original went")
	}

	// Between two places nothing is moved.
	a.send(&cpb.AppToCore{Kind: &cpb.AppToCore_FileOp{FileOp: &cpb.FileOp{RequestId: 3, Destination: here,
		Kind: cpb.FileOp_KIND_MOVE, Paths: []string{"~/models"}, Target: "~", To: box1}}})
	if done := a.fileOpDone(3); !strings.Contains(done.GetError(), "never moved") {
		t.Fatalf("a move between places: %v", done)
	}
}
