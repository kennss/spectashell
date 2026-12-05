# Files — SFTP and the file manager

> Author: Kennt Kim · Created: 2026-10-30 · Last updated: 2026-12-05
>
> Part of SpectaShell's design, [01-DESIGN.md](01-DESIGN.md) §5, moved out of it on 2026-10-30 as
> it was; each decision keeps its date. Sections of other documents are named with them
> (`01-DESIGN.md §3.2`); a bare `§2` is this document's.

## 1. Files: SFTP

**SFTP lives in SDCore's app layer and the terminal uses it first** (Kennt, 2026-10-23). SDCore
speaks SFTP (`github.com/pkg/sftp`, BSD, over the same SSH connection as the shells), and the
terminal uses it where files meet the terminal:

- **Drop to upload.** A file dropped on a remote pane is uploaded, then its path typed, as sdterm
  does with a device file (sdterm.md §2.5): into the user's Downloads on the host
  (`XDG_DOWNLOAD_DIR`, else `~/Downloads`), as AirDrop puts what it receives. A file dropped on a
  local pane on the Mac is only typed.
- **Click to open.** A path a remote command printed (`src/main.py:42`, a name in `ls`), which
  sdterm already finds and underlines (SDTERM-2.md §9.1), is checked with SFTP's `stat` instead of
  SiliconDesk's path query, and opened as the SFTP page opens it (§2): text in the text viewer,
  read from the host, which edits and saves it back on purpose; anything else downloaded into Quick
  Look or its app on the Mac, Quick Look, Share and Save to Files on the iPad and iPhone. Until
  2026-10-26 every path went to Quick Look, which the text viewer, made a day later for the SFTP
  page, was never wired to: Kennt tapped `install_acestep.sh` in a pane on the iPhone and got
  Quick Look's plain text. A file Quick Look shows is not sent back: silent write-back is how files
  get lost.
- **Transfers** show in a list with their progress, and can be cancelled.
- **Hosts without SFTP** (busybox and dropbear on routers): one file at a time over `cat` on an
  exec channel, as SiliconDesk's installer moves its binary.

*Built 2026-10-23, after M4* (it was planned for M3 and left out then): `core/internal/files`
(SFTP or the commands' way, tested both ways against the test server with and without its SFTP
subsystem), `core/internal/bus/files.go` (Upload, Download, CancelTransfer, FindRemotePaths), and
the app's `HostFiles.swift`. What changed from the plan, and why:

- **The transfers list is under each pane**, a line per file with its progress and Cancel, above
  the status line; one that failed says why until dismissed. A Mac window has no toolbar to hang a
  separate list on, and the pane is where the file was dropped and where its path is typed.
- **The iPad sends without a drag** (Send to Host in the window's bar: from Files, from Photos):
  dragging needs a second app on the screen. Photos come in a compatible encoding (JPEG, not HEIC),
  which programs on a host — Claude Code among them — read. Paths are typed once every file of the
  drop or pick has landed, in order.
- **A file goes up under a hidden name and is renamed into place**, and a name already taken gets
  " 2", " 3" before its extension, as the Finder names a copy; the plain SFTP rename fails rather
  than replace a file made meanwhile.
- **Paths are looked up over the terminal's own connection, never a new one** (FindRemotePaths): a
  pane asks while the pointer moves, and a login must not start from that. While the pane's shell
  runs `ssh` onward, nothing is looked up, as in sdterm (sdterm.md §2.13). Until this, a pane on a
  host looked its printed paths up on the Mac's disk.
- **A terminal on a host knows the host's name** (`uname -n`, read once per connection), to tell
  the folders its shell reports (OSC 7, under `$HOSTNAME`) from those of a host reached from it.
  It was given this device's name, so every folder a host's shell reported counted as another
  machine's, its prompts carried none, and no path printed on a host was looked up at all (found
  2026-10-23 when Command-click did nothing; `TestAHostsOwnFolderIsTheTerminals` fails without it).
- **The app writes a host's folders from that host's home** (`$HOME`, read with its name and
  system, sent in `Opened.host_home` and `KeptOnHost.host_home`, and saved with a pane). The app's
  own home is another machine's: an iPad's is its app container, so the iPad showed every folder on
  a host whole, and the Running cards cut them to "/Users…" (found 2026-10-23 on the iPad).
- **A host's file that is not text opens in Quick Look** on the Mac too, which offers its app,
  Share and Save; it is downloaded first into the app's caches, a folder per download.

**Every transfer keeps many SFTP blocks in flight, both ways** (2026-12-05). pkg/sftp reads with
up to 64 requests at once through a file's `WriteTo`, but writes one 32 KB block per round trip
unless asked, and a copy that wrapped the file in a reader to count its bytes read one block per
round trip too. So downloads were fast, and everything else was bound by the round trip: an upload
from a phone over a 120 ms link was about 260 KB/s, a photo of 4 MB some 15 seconds.
`latency_test.go` holds each byte 25 ms each way; before the change, 2 MiB took 3.9 s to upload,
3.9 s to copy to a host, 3.8 s from one and 7.7 s between two, against 0.35 s to download. A host's
file opened for writing now writes what `io.Copy` gives with up to 64 blocks in flight
(`ReadFromWithConcurrency`), and a copy between places reads its source on a goroutine through a
pipe, so both sides pipeline (`copyAll`): 0.49 s, 0.54 s, 0.44 s and 0.87 s. pkg/sftp leaves
pipelined writes off because a failed one can leave a hole before the end; every such write here
goes to a hidden name that is removed on failure, so none is seen. The idea came from rust
commander (`hbbio/rc`), whose 0.3.1 pipelined its SFTP reads; it is GPL, and nothing of its code was
taken.

A file manager for remote hosts follows in M7, made from SiliconDesk's (§2).

## 2. The file manager

**A file manager window for a host's files, made from SiliconDesk's sdfile, after the iPhone (M7)**
(Kennt, 2026-10-23). sdfile, after CDE's dtfile, is SiliconDesk's file manager
([SiliconDesk Docs/apps/sdfile.md][sdfile]): folders as a table or icons, a sidebar of places and
favourites, a path bar, the Finder's shortcuts, copy, cut and paste, duplicate, rename, new folder,
compress and extract, Move to Trash with the freedesktop.org Trash, jobs with progress and Stop,
undo, name conflicts, Get Info, Quick Look, and dragging files between the host and the device.

- **Its design comes whole; its logic is rewritten.** sdfile's logic is a Python app on the host
  (`apps/sdfile`, about 2,600 lines, and the SDK's `folders.py`), which draws through SiliconDesk's
  widget tree; sdTerm has neither the session nor Python. Its decisions and their evidence
  (`sdfile.md` §2) are kept; the work is done by SDCore: listing, reading and writing over SFTP,
  and copying, moving, compressing and extracting as commands on the host (`cp`, `mv`, `tar`,
  `zip`) over exec, so a large copy never travels through the device. The Trash follows the
  freedesktop.org specification, as SiliconDesk's does (`trash.go`, `fileops.py`): items moved
  into `<Trash>/files` with their `.trashinfo`.
- **Its views come with adaptation**: the native tables (`NativeCollection.swift` on the Mac, an
  `NSTableView` hosting SwiftUI cells; `NativeCollectionUIKit.swift` on the iPad and iPhone), which
  sdfile moved to after SwiftUI's lists got in a file manager's way on macOS 27; Quick Look of a
  host file (`HostQuickLook.swift`); dragging to and from Finder and Files (`DragAndDrop.swift`).
  Their widget-tree model and Motif styling are cut, as for the terminal views (01-DESIGN.md §7.2).
- **Hosts, and this device beside them** (Kennt, 2026-10-25; until then hosts only, the Mac's own
  files being Finder's): a host opens from the host book or from a pane ("Open Folder in File
  Manager" on the pane's directory), and this device opens in a second pane beside it, to take
  files between them (§2.1).
- **It is the app layer's**, not the engine's (01-DESIGN.md §3.2): files are not the terminal's
  business.
- **Built in two stages; the first, 2026-10-24**, is what M7's test asks — sort ComfyUI's outputs on
  the box from the iPad and take one to Photos: the SFTP page (a sidebar row on the Mac and the
  iPad, a tab on the iPhone, Open Folder in SFTP in a pane's ⋯ menu) with design README §5's path
  bar and table (a list on the iPhone); a folder asked again every 2 seconds while shown and listed
  again only when it changed (`ListFolder.unless_modified`), so ComfyUI's new outputs appear by
  themselves; New Folder, Rename, Duplicate, Move To… and Copy To… a folder, Move to Trash; Quick
  Look, Share (Save Image) on the iPad and iPhone, Download to Downloads on the Mac; items dragged
  out as files promised and downloaded on the drop, so Photos gets the picture itself; files dropped
  or picked (Files, Photos) uploaded into the folder shown. The work is SDCore's
  (`core/internal/files/manage.go`, `core/internal/bus/folders.go`); the folder needs SFTP, and a
  host without it is told so.
- **A copy or a move never replaces without asking**: in the first stage a name taken became
  "name 2", as the Finder's Keep Both; the second stage asks (below). A move within one disk is a
  rename; across disks a copy, then the original removed, so a stop during the copy removes the
  part copied and never leaves half of each.
- **A long command on a host stops when the device stops it**, though sshd may pass no signal on
  (before OpenSSH 8.1) and closing the channel alone leaves `cp` running: it runs beside a reader of
  the channel's input that ends it at the input's end. The test server ran exec commands with the
  channel as their input, so Go's `Wait` waited for that input to end before it sent the exit
  status, which sshd does not; it now copies the input in a goroutine `Wait` does not wait for, as
  sshd behaves (found when every copy hung under test, 2026-10-24).
- **The Trash is the host's own**: the freedesktop.org home Trash on Linux, with its `.trashinfo`;
  on a Mac host, `~/.Trash`, where the Finder shows it. An item on another disk than the Trash is
  refused, as sdfile refuses it: only a rename, never a copy.
- **The second stage, built 2026-10-24**, is the rest of sdfile: undo of every change, the
  name-conflict question, Compress and Extract, Get Info with permissions, the search of
  subfolders, the host's places, favourites and disks, the icon view with thumbnails, the Trash
  shown with Put Back, copy and paste through the clipboard, dragging items onto folders, and the
  platform's own tables. The work is SDCore's (`core/internal/files`: `manage.go`, `trash.go`,
  `archives.go`, `walk.go`, `places.go`, `thumbs.go`; `core/internal/bus/folders.go`,
  `lookups.go`); the app's is `FilesModel.swift`, `FileHistory.swift`, `FileThumbnails.swift`,
  `FilesSheets.swift`, `FilesPlaces.swift`, `FilesCollection.swift`, `FilesGrid.swift` and the
  tables `FilesTableMac.swift` and `FilesTableUIKit.swift`. Settled while building it:
- **Every change says what each item became** (FileOpDone's FileChange: from, to, whether it left
  where it was, and where an item it replaced went in the Trash), and that is what the undo
  reverses. sdfile's rule for each kind is kept: what a change made (a copy, a new folder, an
  archive, what an archive held, an item put back) goes to the Trash, so a redo puts it back; a
  moved item moves back; an item trashed is put back; permissions are set back. An undo puts items
  at exact places (FileOp.exact), never replacing what is there.
- **One undo history for the app, at most 100 changes** (sdfile's), shared by every window's file
  manager and remembering each change's host. An undo runs as one FileOp after another from the
  change's state, which each op's changes update item by item: one that fails part way keeps what
  it did and stays to be tried again, and the next try does only what is left (sdfile: "An undo
  that fails stays on the stack"). The undo is on the Edit menu while a collection has the
  keyboard, in the folder's ••• menu, and beside the status line's report, so a touch screen
  without a keyboard has it too.
- **A name taken where items go asks** (NameTaken, answered with AnswerNameTaken), as sdfile asks:
  Replace, Keep Both, Skip or Stop, with Apply to All when items are left; the question shows both
  items' size and date. It is asked for copies, moves, drops, pastes and Put Back. Replace puts the
  item there in the Trash first, so the change can be undone, and puts it back when the item that
  was to take its place then fails. A folder holding the item placed is never replaced by it. A
  duplicate never asks: it is "name 2". A change waiting for an answer waits until the user answers
  or stops it.
- **A drop follows the Finder** (KIND_PLACE): moved within one disk, copied from another, the
  original kept; Option copies. Items dropped on the folder they are in stay where they are.
- **Copy and paste follow sdfile.** Copy puts the items on the device's clipboard as files fetched
  only when pasted where files go, as this app's items, and as their paths, one per line; Paste
  takes this app's items of the host shown (moved when they were cut, and only once), else files
  from elsewhere (uploaded, as a drop), else host paths in the text (a path copied in a terminal).
- **The Trash shows where each item came from and when** on Linux, from its Trash Info files,
  read by one command for the whole Trash rather than a round trip per item; the dates are written
  in the host's local time without a zone, so the host's offset from UTC is asked with the Trash's
  place, once per connection. A Mac host's Trash keeps no record the host can read (the Finder's
  is in `.DS_Store`), so there only an undo, which remembers the place, puts an item back. Put
  Back makes the item's folder again. Delete Immediately and Empty Trash are asked first and
  delete only what is in the Trash's own folder: the core refuses a path outside it.
- **The Linux Trash is tested on a Mac** with a stand-in `uname` first on the test commands' PATH,
  and a stand-in `stat` puts a test folder on a disk of its own, so moves across disks and drops
  are tested too; the code under test is the same.
- **Compress and Extract use what the host has**, as sdTerm puts nothing of its own there (sdfile
  wrote archives in Python on the host): a zip is made with zip, else bsdtar (a Mac's tar), else
  python3's zipfile (which stores what a link points to); a zip is opened with unzip, bsdtar or
  python3; a tar of any compression with tar. A host with none is told which it lacks. Nothing half
  made is left looking whole: a zip is written under a hidden name and renamed into place, an
  archive taken apart in a hidden `.<archive>.extracting` beside it. An archive never writes
  outside its folder: checked 2026-10-24, unzip and python3 put `../escaped.txt` inside, bsdtar
  refused it and failed, all three stripped an absolute name; then links pointing outside the
  staging folder are left out and said, set-id bits dropped, and pipes, sockets and devices
  removed. One item gives that item; several, a folder named after the archive.
- **Get Info and the search walk the folders over SFTP**, one READDIR a folder bringing every
  entry's size and type, eight folders read at once, links never followed. Get Info shows the
  count growing (every 0.25 s), the owner and group from `stat` (GNU's or BSD's), and the inode's
  change time, as sdfile's does; its nine rwx bits are set by Apply, one change that can be undone.
  The search streams what it found every 0.25 s and stops at 5,000 (sdfile's numbers); a name
  matches case aside and in either Unicode form, a Mac host's names being decomposed; hidden items
  are searched only when shown. The search field's scope is This Folder (a filter) or Subfolders.
- **The places are the window's sidebar's, while SFTP shows a host**: the design handoff draws no
  sidebar of the file manager's own (README §5), so the host's home, Desktop, Documents and
  Downloads (XDG user-dirs, read rather than run), its ComfyUI folders, the computer, its
  favourites, its Trash and its disks (Linux's mountinfo, folders.py's rule; a Mac's `/Volumes`)
  follow Library there, below rows that never move, and items dropped on one go into it. The path
  bar's host name opens them as a menu on every device, the iPhone's only one.
- **Favourites belong to a host of the book and sync with it** (HostBook's SavedFavourite, a record
  each, 06-SYNC.md §1), as saved forwards do; a host removed takes them. A host of `~/.ssh/config`
  has none.
- **Thumbnails are made on the host when it has a tool**, so a folder of ComfyUI's outputs costs a
  few kilobytes a picture: vipsthumbnail, ImageMagick, ffmpeg (pictures and films; the GPU box has
  ffmpeg and pdftoppm and no ImageMagick, 2026-10-24), a Mac's sips, poppler's pdftoppm for PDF.
  Without one, a picture or a PDF of at most 16 MiB is sent whole and scaled on the device
  (ImageIO, the PDF's first page), which keeps only the small picture, on disk by host, path, size
  and time. At most three are made at once per core: each is an exec channel of the host's
  connection, which OpenSSH allows ten of at once (MaxSessions), shared with the terminals. The
  icon view and the table are a choice kept for the next window; the Trash and a search are always
  a table, as sdfile's.
- **Text opens in a viewer of sdTerm's own, Quick Look the rest** (Kennt's review, 2026-10-24: Quick
  Look showed a script as white text and "install-agent" without its extension). A file is text by
  its name or type, or, when its name says nothing (no extension, an executable), by its bytes: the
  core reads its first part (ReadFile) and calls it text when the first 8 KiB are UTF-8 without NUL,
  sdfile's rule. The viewer shows the name whole, the terminal's colour scheme and font, line
  numbers, Find, and colours for shell, Python, JSON, YAML, config files, Dockerfiles and logs — a
  small scanner per syntax, coloured from the scheme's ANSI palette, so a file reads as the shell
  does (a Dockerfile as shell, its instructions keywords at a line's start). At most 8 MiB is read:
  a file's start, a log's end (it opens at its end), and the view says what it leaves out. Follow
  reads what the file grew by every 2 seconds, as `tail -f`, and reads its end again when it got
  shorter (rotated). The colours are made off the main thread: a 5 MiB ComfyUI-style log scanned in
  72 ms optimised (0.64 s in a debug build) and coloured whole in 1.4 s in a debug build, under a
  spinner. The line numbers are the file's lines, drawn beside each line's first layout fragment on
  screen, so a wrapped line keeps one number. A file whose name has no extension and may be run
  shows EXEC on its icon: its bytes are not read for a list, so a built program and a script are not
  told apart there. The viewer's text size is its own, kept on the device and pinched, or ⌘+ and ⌘−:
  the iPhone's terminal is set small to hold its columns, too small to read a file by (Kennt,
  2026-10-24). A new size or appearance is applied to the text shown, in place; building it again
  from what was read would drop text typed and not saved.
- **A text file is edited in the viewer and saved back** (Kennt, 2026-10-24): Edit makes the text
  view take typing, with the platform's undo and no smart quotes, dashes or corrections (they would
  change a script); a pause in typing colours the text and numbers its lines again, off the main
  thread. Save (⌘S) sends the text with the size, time and SHA-256 of the bytes read (WriteFile),
  and the core writes only when the file is still those: SFTP gives the time in whole seconds, so a
  change within the second the file was read, keeping its size, shows only in its bytes, which the
  core reads again to hash. A file changed meanwhile is not written; the user reloads it or saves
  anyway. The text goes to a hidden file beside the original, takes its mode, and is renamed over
  it in one step (posix-rename@openssh.com, else the host's `mv -f`), so a cut connection leaves the
  original whole; a file another account owns is written in place, so its owner stays. A link is
  saved through to its target, the links followed by the core (SFTP's realpath resolves them on
  OpenSSH's server only). Only a file read whole whose bytes are its text exactly can be edited: a
  byte that is not UTF-8 would be changed by a save no one asked for (CRLF and a byte order mark
  are kept). Leaving with changes not saved asks first; following and editing exclude each other.
- *Later, if wanted:* the Files app's view of hosts, a File Provider extension that shows each host
  in Files for every app to open and save into. Nothing of SiliconDesk's applies, and it runs in a
  process of its own with its own SSH connections and its own way to reach the device key, so it
  would be a milestone of its own after M7.

### 2.1 Two panes, and this device

**The SFTP page shows two places side by side, each a host or this device, and items dragged from
one to the other are copied there** (Kennt, 2026-10-25, after Termius's SFTP page: a host on the
left, "Select Host" or Local on the right). Before it, files went between a host and the device
only through the Finder or Files beside the app — on the iPad a second app on the screen — and
between two hosts only through the device by hand (download, then upload).

- **This device is a place like a host, reached without SSH.** Its Destination says `this_device`,
  and every message of the file manager (ListFolder, FileOp, GetInfo, SearchFiles, ListPlaces,
  MakeThumbnail, ReadFile, WriteFile) works on it as on a host, so the whole of §2 comes with it:
  undo, the name-taken question, the Trash, Compress and Extract, Get Info, the text viewer. The
  core's `files.Host` reads and writes through a file system that is SFTP's for a host and the
  device's own (Go's `os`) here, and runs its commands where they can run: a host's exec channels,
  the Mac's own `/bin/sh` (the Mac app is not sandboxed, 01-DESIGN.md §1.1). *Turned down:*
  pkg/sftp's server over a pipe in the process, which would have kept one code path for listing and
  reading, but renames over an item already there (`os.Rename`), where the code relies on a rename
  that fails (OpenSSH's); and the device done in Swift, which would have been the file manager
  written twice.
- **The Mac shows all of itself; the iPad what iOS lets an app reach.** On the Mac the home is the
  user's, and the places, the Trash (`~/.Trash`, the Finder's) and the tools are a Mac host's. iOS
  shows no app the whole device: the iPad's home is the app's own Documents, which Files shows as
  On My iPad › SpectaShell (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`), and
  folders the user picks in Files — iCloud Drive, a drive on USB, another app's folder — are kept
  as security-scoped bookmarks of this device (they are not synced: a bookmark names a place on
  one device) and shown under the home in the places. The Photos library is no folder; pictures
  come and go as before (Upload from Photos, Save Image).
- **Where no command can run, the work is Go's.** iOS starts no processes, so on the iPad the core
  does in Go what commands do on a host: a copy (`cp -a`: folders, files with their mode and time,
  links as links; an APFS clone first, which is instant and keeps everything, `clonefile`), a
  removal (`rm -rf`), the disk an item is on (`stat`'s device), the Trash (freedesktop.org's layout,
  as a Linux host's, so Put Back knows where each item came from, in a hidden `.Trash` of the
  app's Documents, which Files does not show), Compress (Go's `archive/zip`) and Extract (zip and
  tar, gzip and bzip2: Go's; another compression is refused and said), with the rules of §2
  kept: nothing half made left looking whole, nothing written outside the archive's folder, no
  set-id bits, pipes or devices made. A Mac's metadata in an archive is left out: the Mac's `tar`
  puts `._<name>` (AppleDouble) beside each item, which its bsdtar turns back into extended
  attributes and Go would make files of (seen 2026-10-25), and the Finder's zips hold `__MACOSX/`.
  The same code runs in `go test` on the Mac, which tries every behaviour of the file
  manager on a host with SFTP, a host without it, the Mac itself and the device without commands.
- **The iPad's Trash records its own items relative to Documents**, as the specification writes a
  disk's own Trash's: Apple says an app's folder may move at an update, and an absolute path would
  then name a place gone. An item of a folder picked in Files is recorded whole.
- **A rename never replaces.** On a host it is SFTP's rename, which OpenSSH's server refuses over
  an item there; on the device `renamex_np` with `RENAME_EXCL` (Darwin) or `renameat2` with
  `RENAME_NOREPLACE` (Linux, for tests elsewhere), the same promise.
- **Between two places, items are copied, never moved: the originals stay** — the Finder's rule
  across disks, and Termius's between its panes. A drag and a paste, of a cut too, copy; the
  report says the originals stayed. So an undo takes the copies to the Trash of the place they went
  to and nothing else; a move whose second half could fail on another host would have been an
  undo of two places in one step.
- **The core takes items from one place to the other without keeping them** (FileOp's `to`): each
  file is read from the first place and written to the second as it comes, a folder made as it is
  walked, so a model of several gigabytes goes from the GPU box to calidalab without the iPad's
  disk. What arrives is written under a hidden name and renamed into place when whole, as an
  upload is (§1); a stop or a failure removes the part written. Modes and times are kept, links
  stay links. A name taken there asks as any copy does (§2), its Replace putting the item there
  in that place's Trash. Both places need SFTP (the device has its own).
- **A copy between places says how far it is** (FileOpProgress: bytes done of the bytes counted
  first, and the item on its way, every 0.25 s), in the status line with Stop. Two panes on one
  host copy there, as a drop within one pane does, never through the device.
- **The second pane is the Mac's and the iPad's**, opened from the path bar (Split); each of two
  closes itself with the ✕ in its own path bar, the other staying as the one pane (Kennt,
  2026-10-30: one square button in both panes closed the right whichever was pressed, and did not
  read as closing); it starts as Termius's "Select Host": this device first, then the book's groups
  and hosts. Each pane is a FilesModel of its own with its history in the app's one. The iPhone
  keeps one pane, its screen holding one list: this device is in its host list. The panes are the
  window's while it is open, as the one pane is: what a file manager shows is not saved.
- **The places in the sidebar are the focused pane's** (§2): a click in a pane makes it the one
  the sidebar, the path bar's menus and the Edit menu act on. They are set under SFTP's row,
  indented as Running is under Hosts, headed by the place's tile and name (Kennt, 2026-10-30, a
  review: at the foot of the list, under Library, "CalidaLab: Home, Computer, Trash" read as the
  app's own menu).
- **The pane in use is said by its selection too**: the other pane's is drawn grey
  (`FilesCollectionActions.active`), as the Finder greys a window's not in front; the 2-point line
  over the pane was the only sign, and a review found it weak once Tab moves between them.

**The two panes have Norton Commander's keys, the Mac's first** (Kennt, 2026-10-30, after a review
of the page: "Norton Commander as it was"; `FileShortcut`, one table for every collection). Tab and
Shift-Tab give the other pane the keyboard; Shift-Command and an arrow copy the selection to the
pane on that side, with Option move it; Shift-Command-N makes a folder and Option-Command-V moves
what was copied here (Move Item Here), the Finder's keys; F5 copies, F6 moves, F7 makes a folder
and F8 moves to the Trash beside them. The F keys come second because a Mac keyboard sends its
brightness and media keys without fn, and the iPad's Magic Keyboard has none.
- *Where they are handled:* in the collections, as Return and Space are — the Mac's and the iPad's
  tables and the icon view — not as key equivalents of the menu bar, which AppKit answers before the
  view holding the keyboard: Shift-Command-Left and Right select to a line's ends in the search
  field and a name being typed, and Tab moves out of them. New Folder and Move Item Here, which no
  text field uses, are the Mac's Edit menu's too; the items' menus show the arrows beside Copy to
  and Move to.
- *A move between two places stays a copy* (above): Move to and its keys act when both panes show
  the same place, and are not offered otherwise. F8 moves to the Trash rather than deleting, as
  Norton Commander's did, so Undo brings the items back.

[sdfile]: ../../../SiliconDesk/Docs/apps/sdfile.md
