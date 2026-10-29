# sdTerm — design

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-10-29
>
> Status: **draft for Kennt's review.** The direction and the three decisions in
> [AGENTS.md](../AGENTS.md) are agreed; everything else here is a proposal until Kennt agrees to
> it, and §10 lists what he decides.

---

## 1. What sdTerm is

A terminal for the Mac, the iPad and the iPhone, made from SiliconDesk's sdterm. In SiliconDesk a
terminal lives on the Linux host the desktop runs on; sdTerm is the same terminal on its own, able
to reach any machine:

- **On the Mac, local shells** — the Mac's own terminal, as iTerm2 and Ghostty are.
- **Any machine over SSH** — a server, a NAS, a router, a container — with nothing installed on it.
- **Shells that outlive the connection** on a machine where sdTerm may put a small program of its
  own, the keeper: a dropped Wi-Fi, an iPad asleep, the app quit or updated, and the shell is still
  there, with its screen, when sdTerm comes back. On the Mac, local shells run in keepers too.

What it is for is the way Kennt works: Claude Code and long training runs left working on the GPU
box, other machines reached from wherever he is, from a Mac, an iPad or an iPhone. sdterm already
does this inside SiliconDesk, and its second stage ([SiliconDesk SDTERM-2.md][sdterm2]) made it the
terminal he reaches for instead of cmux, iTerm2 and Termius. sdTerm keeps all of that and drops
the condition that the machine runs SiliconDesk.

### 1.1 Platforms

macOS 15, iPadOS 18 and iOS 18 or later, SiliconDesk's own minimums, so the code taken from it
needs no new availability checks. The Mac app is distributed directly (Developer ID, notarized, not
sandboxed); the iPad and iPhone app goes through the App Store and TestFlight
([AGENTS.md](../AGENTS.md)). The iPhone is new: SiliconDesk's client runs on the Mac and the iPad
only.

### 1.2 In and out of scope

| In | Out |
|---|---|
| Everything sdterm has: tabs and splits, the whole history, find, links, drops, OSC 52, the kitty keyboard's first level, Korean input, notifications and agent status, shell integration, a choice of font, the scroll bar, tab information and ports, the host book, snippets, the iPad key row, triggers, paste history, reopening after a restart | Pictures in the terminal (`imgcat`, kitty graphics, sixel), as in sdterm (SDTERM-2.md §1.1) |
| Local shells on the Mac, kept in keepers | Local shells on the iPad and iPhone: iOS runs no shell |
| SSH to any host, with or without a keeper | mosh's UDP transport (§10) |
| The iPhone, with its own layout | A credential vault synced across devices, as in sdterm (SDTERM-2.md §7.4) |
| SFTP in the terminal, and a file manager for hosts and this device from sdfile, two side by side (§5.5, §5.6) | A file manager of the Mac's on its own, without a host beside it: Finder's job |

## 2. Principles

1. **One emulator, in the app.** SiliconDesk's Go emulator is built for Apple platforms and linked
   into the app. There is no second emulator, in Swift or anywhere else, to keep equal to it.
2. **The views draw frames and never parse output.** The emulator turns output into frames of
   changed rows, history and cursor (SiliconDesk PROTOCOL.md §7.3), and the views apply them, as
   SiliconDesk's client does. So the views come from SiliconDesk nearly unchanged, and a frame
   source on a host could be added later without touching them.
3. **A byte stream is enough.** Whatever carries a program's input and output — a local keeper's
   socket, an SSH channel, a keeper reached over SSH — can be a terminal. A host needs nothing of
   sdTerm's to be useful; a keeper only adds what a bare stream cannot keep.
4. **A replay rebuilds state and never announces it** (SDTERM-2.md §2.2): output a keeper replays
   after a reattach rebuilds the screen, its marks and status silently, with no notification, bell
   or clipboard write — and as a client connected all along drew it, each stretch at the size it
   was written at (§5.1).
5. **Nothing secret leaves the device it was made on, or reaches a disk in the clear.** Device keys
   live in the Secure Enclave; the paste history is in memory only (sdterm.md §2.5).
6. **Take SiliconDesk's code before writing new code, and its decisions with it.** A file copied
   from SiliconDesk keeps its header's history and names its origin (AGENTS.md). A decision it
   carries is changed here only with new evidence, written down beside it.
7. **No edits to the user's shell files.** Shell integration is injected when a shell starts, as
   sdterm does (SDTERM-2.md §4.3), and can be turned off.

## 3. Architecture

sdTerm is two programs and one library:

```text
 The app (Swift)                                  SDCore (Go, linked into the app)
┌──────────────────────────────────┐  messages  ┌──────────────────────────────────────────┐
│ windows, tabs, splits, menus     │ ─────────▶ │ terminals: emulator + frames (termhost)  │
│ terminal views (from SiliconDesk)│ ◀───────── │ links: local keeper │ SSH shell │ SSH    │
│ TerminalModel (from SiliconDesk) │  frames,   │        keeper                             │
│ host book, settings, key row     │  events    │ SSH client: hosts, auth, jumps, forwards  │
│ device key (Secure Enclave)      │ ◀─ sign ─▶ │ keeper installer, ~/.ssh/config reader    │
└──────────────────────────────────┘            └──────────────────────────────────────────┘
                                                      │ Unix socket          │ SSH
                                                      ▼                      ▼
                                      spectashell-keeper on this Mac    spectashell-keeper on a host
                                      (local shells)               (optional), or a plain shell
```

- **SDCore** is SiliconDesk's terminal machinery, built as a static library for iOS, the iOS
  Simulator and macOS (§4). It owns every byte that moves: it runs the emulator, makes the frames,
  speaks SSH and the keeper protocol. It has no user interface.
- **The app** is Swift. It draws, takes the keyboard and input methods, holds the device key in the
  Secure Enclave and asks the user what only the user can answer (a password, a new host key, Face
  ID). It never parses terminal output and never opens a socket.
- **spectashell-keeper** is a small Go program that holds a shell and its last output (§5.3). The
  Mac app carries one for its local shells; SDCore uploads one to a host when the user lets it.

### 3.1 Decisions

**SDCore owns the I/O, SSH included; the app owns the screen** (Kennt, 2026-10-23). The SSH library
SiliconDesk uses, swift-nio-ssh 0.15, has no RSA and no keyboard-interactive login: its
`UserAuthenticationMethod` offers only `none`, `password` and `publicKey`, and SiliconDesk's own
`SSHConnection.swift` says "RSA is not supported". SiliconDesk never needed them, since it reaches
one box it sets up itself; a terminal that reaches *any* host does — a NAS or router with an RSA
key, a server that asks for a one-time code. SiliconDesk's Swift SSH also has no shell with a
pseudo-terminal, no agent, no jump hosts and no keys from `~/.ssh`, all of which sdTerm needs. Go's
`golang.org/x/crypto/ssh` has all of them, with `ssh/agent` and `ssh/knownhosts`. *Evidence
(2026-10-23):* x/crypto v0.58.0 built as a C archive for `ios/arm64`, and on the Mac ran and listed
11 public-key algorithms. With SSH in Go, SiliconDesk's Go terminal code works as it was written:
`termhost` reads a keeper stream with its own goroutines, and the keeper client needs only a stream.
*Cost:* SiliconDesk's `SSHConnection`, `Tunnel` and `BrowserProxy` are not taken; its device key,
Face ID gate, known-hosts format, key install script and host installer are (§7). *Turned down:*
keeping SSH in Swift and forking swift-nio-ssh to add RSA and keyboard-interactive — owning a fork
of an SSH implementation's cryptography is the debt this project must not take on.

**The frames keep SiliconDesk's message shapes, under the terminal engine's own name.**
`TerminalModel` consumes only the `Terminal*` messages of SiliconDesk's `terminal.proto`, and
`termhost.Frame` produces exactly those. Keeping their shapes — fields, numbers, meanings — is what
lets the views and the model come over nearly unchanged. They are copied into the engine's own
`terminal.proto`, in a package of its own (§3.2), not referenced as SiliconDesk's
`silicondesk.protocol.v1`, and the Swift types lose SiliconDesk's `SD` prefix. Encoding a frame of
changed rows and decoding it again costs little next to drawing it. *Evidence (M0, 2026-10-23, an
M1 Max):* the worst frame short of history — 200 × 60 cells, every row changed, a new colour every
8 characters, 23 KB — took 0.33 ms to build and encode in Go (`frame_bench_test.go`) and 0.41 ms to
decode and apply in Swift, release build (`FrameCostTests`): under 1 ms of the 16 ms between
frames. Because
SDCore and the app are built together into one binary, the messages between them are not a frozen
protocol: they change in one commit, both sides at once. Only the keeper protocol is frozen (§5.3),
because keepers outlive builds.

**The pacing moves from SiliconDesk's session into SDCore.** At most one frame per 16 ms per
terminal, at most two the app has not applied, and frames held while a program holds synchronized
output, up to 150 ms (SiliconDesk PROTOCOL.md §7.4). On a network it kept a slow link from falling
behind; in the app it keeps a flood of output (`cat` of a large file) from flooding the main
thread with frames it cannot draw, and typing still echoes at once.

### 3.2 The terminal engine and the dependency direction

**The terminal is an engine that knows nothing of sdTerm's app or of SiliconDesk; everything depends
on it, it depends on nothing of theirs** (Kennt, 2026-10-23). *Why:* so the engine can be taken out
whole, and SiliconDesk could one day use it in place of its own copy, with nothing to untangle
either way.

**The engine is not sold on its own** (Kennt, 2026-10-29). It was kept apart to be sold or licensed
by itself; it now stays apart so that what runs on a user's host can be read. The keeper put on a
host is not the keeper's code alone: `cmd/spectashell-keeper` links the engine's emulator (`term`),
`termhost`, `paneinfo`, `shellinteg` and `telnet`, and what were then the app layer's `hostkeeper`,
`hostboot`, `procs`, `pages` and `console` (`go list -deps`, 2026-10-29), since the keeper reads an
agent's status and the shell's folder itself, with no app attached. Publishing the keeper's source
therefore means publishing the engine with it; a keeper without the emulator would lose a pane's
amber mark on every other device.

**The engine and the keeper program are their own repository, `kennss/spectashell-keeper`, mounted
at `engine/` as a Git submodule** (Kennt, 2026-10-29; private until the public beta, when it is
published under Apache 2.0). *Why:* everything a host runs is then in one repository that can be read, and the app builds
from the exact commit it records, so the published source is the source of the published keepers.
A Go module required by version was weighed and not taken: working on both at once would have
meant a `go.work` pointing at a local checkout, and an app built from uncommitted engine code
would ship keepers no published commit makes. A copy synchronised into a public repository was
not taken either: two places drift.

- **What moved.** The five packages the keeper links went to `engine/host/`, the program to
  `engine/cmd/spectashell-keeper`, its build to `engine/scripts/build-keeper.sh` and the keeper
  protocol to `engine/Docs/KEEPER.md`. `hostkeeper` was split: what the program's commands read
  and print stayed in it; running them over SSH (`Start`, `List`, `Attach`, `Join`,
  `RelayPages`) became the core's `keeperssh`, so the keeper links no SSH and the repository holds
  none. The module's path is `github.com/kennss/spectashell-keeper`.
- **What stayed.** SSH, the installer, the message layer and `core.proto` (`sshc`, `install`,
  `bus`) are the app's and stay in this repository, as do this document, whose paths and
  sections the engine's comments name; the engine's README says so. TerminalKit, the engine's
  Swift side, stays under `client/` too: a host runs none of it.
- **The engine's history starts anew there.** Its earlier commits stay in this repository's
  history, which named real machines and users; the new repository's first commit is the engine
  as it was on 2026-10-29, with those names replaced by examples.
- **A change to the engine is two commits:** one in `engine/` (its own repository), then one
  here that records the new commit of the submodule with the app's side of the change.
- **The host keepers can be rebuilt by anyone.** `build-keeper.sh` builds with the Go toolchain
  that `engine/go.mod` names (`GOTOOLCHAIN`), `-trimpath` and no VCS stamp, and writes
  `hosts/SHA256SUMS`: the same commit and build id give the same Linux binaries, byte for byte, so
  the checksums a host's keeper is compared with can be checked against the source.

```text
            SiliconDesk (later, if ever)        sdTerm's app layer
                         │                              │
                         └──────────────┬───────────────┘
                                        ▼   depends on
                              the terminal engine
                      (knows neither of them; imports neither)
```

| Layer | Go (`core/`) | Swift (`client/sdTermKit/`) |
|---|---|---|
| **Engine** (`engine/`, `client/TerminalKit/`) | `term`, `termhost` with its `Link` interface, `keeper` (the keeper, its protocol, its client, the local link), `shellinteg`, `paneinfo`, `telnet`; the engine's `terminal.proto`; and the keeper program, `host/` (`hostkeeper`, `hostboot`, `procs`, `pages`, `console`) and `cmd/spectashell-keeper` | `TerminalKit`: the model, the views, the renderer, find, links, fonts, themes, the key row; the engine's generated messages |
| **App** (`core/`, `client/sdTermKit/`, `client/sdTerm/`) | `sshc` (SSH, SFTP, and the SSH links), `sshconfig`, `install`, `keeperssh` (the keeper's commands on a host, over SSH), `bus` and `core.proto`, `cmd/sdcore` | `SDCoreBridge`, `Identity`, sync, and the app: windows, tabs, settings, the host book |

- **A link is the engine's interface, not anyone's protocol.** `termhost` reads and writes through
  `Link` — output with an optional end of replay, input, resize, hang up, detach — and knows no
  transport. The keeper is the engine's: its wire format is the engine's own document
  (`engine/Docs/KEEPER.md`, written from SiliconDesk's `protocol.go`), not a SiliconDesk-internal
  protocol, so whoever uses the engine can hold shells in keepers. The local keeper link is the
  engine's (a Unix socket); the SSH links live in the app layer and implement `Link`, since SSH is
  the app's business, not the terminal's.
- **The engine's messages are the engine's.** `terminal.proto` lives under the engine, in its own
  package; `core.proto` (connecting, questions, the host book) is the app layer's and imports it,
  never the reverse.
- **The engine's own name is sdterm** — the terminal it was in SiliconDesk. Its shell integration
  keeps sdterm's names (the scripts, `SDTERM_*` variables, OSC 133's `sdterm_started` option): they
  are the terminal's, and hosts where SiliconDesk installed the scripts already send them.
- **Nothing in the engine is named after SiliconDesk or sdTerm's app.** No `SD` prefixes, no
  `silicondesk` paths or identifiers, no `TERM_PROGRAM` baked in: what a host program should be
  told is given to the engine by its user. Only the header notes name the SiliconDesk file a piece
  came from (AGENTS.md).
- **The keeper program is the exception, and kept to its corner.** `engine/host/` and
  `engine/cmd/spectashell-keeper` are sdTerm's keeper program: they may name it and SpectaShell, and
  import the engine; nothing else in the engine imports them, which `scripts/check.sh` checks.
- **The direction is held by construction and checked.** The engine is a Go module and a Swift
  package of its own (§8), so it cannot import the app layer without requiring it.
  `scripts/check.sh` also fails when the engine's `go.mod` or `Package.swift` gains a dependency
  that is not on the allowed list (§8.1).
- **SiliconDesk is not changed now.** sdTerm copies its code (AGENTS.md); the engine is only built
  so that SiliconDesk *could* depend on it later, never the other way round.

## 4. The core in the app

### 4.1 Building Go for the app

SDCore is a Go `main` package built with `-buildmode=c-archive` for `ios/arm64`, the
`ios/arm64` simulator and `darwin/arm64` + `darwin/amd64` (one universal archive), and the three
are put into one `SDCore.xcframework`. *Evidence (2026-10-23):* SiliconDesk's `internal/term`,
unchanged, built this way for all four with Go 1.27.2 and Xcode 27.0; the framework was accepted by
`xcodebuild -create-xcframework`; on the Mac a C caller fed it 3 MB of output in 0.36 s, and the
linked test program was 2.3 MB. The archive holds the Go runtime, so the whole core adds about 3 to
5 MB to the app (to be measured with the SSH code in M0).

Go needs a C compiler for cgo; the build uses Xcode's `clang` with each SDK's `-isysroot`, run by
`scripts/build-core.sh`, which each scheme runs before Xcode plans the build, when a Go source
changed (AGENTS.md: a build phase ran too late, and the app linked the previous core). The
framework is a build product, never committed.

### 4.2 The boundary: messages both ways

The C interface is three functions, as SiliconDesk's app stream is one stream of messages:

```text
sdcore_start(callback)            the callback receives every message from SDCore
sdcore_send(bytes, length)        one message to SDCore
sdcore_stop()                     ends every connection; keepers are left running
```

A message is a protobuf `AppToCore` or `CoreToApp` (the app layer's `core.proto`), whose terminal
parts are the engine's `terminal.proto` messages (§3.2) — `TerminalOpen`, `TerminalInput`,
`TerminalResize`, `TerminalAck`, `TerminalFrame`, `TerminalEvent` — and whose other parts are
sdTerm's: connecting to a host, the questions SDCore asks (§4.3), the host book from
`~/.ssh/config`.

- **Threading.** SDCore calls the callback from its goroutines; the app copies the bytes and hands
  them to the main actor. The callback never blocks, as termhost's callbacks never may.
- **Questions are messages too.** A signature with the device key, a password, a new host key, a
  keyboard-interactive prompt: SDCore sends a `Question` with an id and its goroutine waits; the app
  answers with `Answer {id}`. Nothing calls back into Swift synchronously, so no Go goroutine ever
  waits on the main thread from inside a C call.
- **Memory.** iOS ends an app that uses too much; SDCore sets Go's soft memory limit
  (`debug.SetMemoryLimit`) from what the app reports it may use, and each terminal's history keeps
  SiliconDesk's 10,000 lines unless the user changes it.

### 4.3 The device key stays in Swift

The Secure Enclave key cannot leave the Secure Enclave, and Go cannot reach it. SDCore's SSH signer
for the device key sends `Question {sign: data}`; the app signs with CryptoKit and answers. The
key, its Face ID or Touch ID gate and its record in the Keychain are SiliconDesk's
`DeviceIdentity.swift` and `DeviceOwner.swift`, taken whole (sdterm.md, commit `ab7a688`). Keys
read from `~/.ssh` on the Mac, and keys an agent holds, are used by SDCore directly; it asks the
app only for a passphrase.

### 4.4 Signals, crashes and panics

The Go runtime installs signal handlers in the app's process, and depends on them: a nil pointer
in Go code arrives as `SIGSEGV`, which Go's handler turns into a panic. In a C archive it handles
the synchronous signals (`SIGSEGV`, `SIGBUS`, `SIGFPE`) and `SIGPIPE`, and passes on those it did
not cause to the handler installed before it (Go's `os/signal`, "Go programs that use cgo").

- **No in-process crash reporter.** One that installs its own signal handlers after Go's would
  take Go's panics for crashes, or Go's would hide its reports. sdTerm collects no metrics anyway;
  Apple's crash reports are written by another process from Mach exceptions, and are unaffected.
  Any native signal handler the app ever needs is installed before SDCore starts, with
  `SA_ONSTACK`, as the Go documentation requires.
- **A Go crash is written down, and read at the next start.** SDCore hands the Go runtime a file
  for its fatal reports (`runtime/debug.SetCrashOutput`, `Start.crash_file`): any goroutine's
  unrecovered panic or fatal error, the engine's included, is written there with every goroutine's
  stack before the app ends, and the next start returns it in `Ready.previous_crash` for the app's
  log. *Turned down:* recovering in each goroutine the message layer starts — it would miss the
  engine's own goroutines (a terminal's reader and writer, the pacers' timers). Go's symbols are
  kept in the archive (no `-s -w`), so Xcode's dSYM names Go frames.
- *To check in M0*, on the Mac and the iOS Simulator: a deliberate panic and a deliberate nil
  dereference in a test build each leave a crash report whose Go frames are named, and the
  runtime's report in the next start's log.

## 5. Connections

Each terminal has a **link**: where its bytes go and come from. SiliconDesk's `termhost` reads only
from a keeper connection; sdTerm gives it a small interface — output with an optional end of
replay, input, resize, hang up, detach — with three kinds behind it.

| Link | Where | Outlives a lost connection | What it knows besides the stream |
|---|---|---|---|
| Local keeper | Mac only | Yes, and the app quitting or updating | What runs in the shell (§5.1) |
| SSH shell | Any SSH host | No | Nothing |
| SSH keeper | A host where spectashell-keeper may be put | Yes | What runs in the shell (§5.3) |

What travels inside the stream — titles, the working directory (OSC 7), shell integration's marks,
notifications, agent status — works on every link alike, because the emulator in SDCore reads it.

### 5.1 Local shells on the Mac

Every local shell runs in a keeper, as every shell does in SiliconDesk: the app carries
`spectashell-keeper` (built for the Mac, signed with the app) and starts one per shell with
SiliconDesk's handshake (`keeper.Start`: a JSON configuration on standard input, `ready` on standard
output, `Setsid`). So quitting the app, updating it or a crash leaves every shell running, and the
next launch gives each back with its screen, as SiliconDesk's sessions do; after a restart of the
Mac, which no shell survives, the app asks and reopens (sdterm.md §2.3), with the Mac's boot time
(`kern.boottime`) in place of Linux's `boot_id`.

- **The keeper the app carries is replaced by a rename, never written over.** *Bug fixed
  (2026-10-23):* two shells ended when a rebuild copied a new `spectashell-keeper` over the old file
  in place; the system killed their keepers at their next page-in ("SIGKILL (Code Signature
  Invalid)", an invalid page, in both crash reports, at the minute of each build). The build now
  copies and signs it under a temporary name and renames it into place, so running keepers keep
  their own file. *Evidence:* with a keeper running, a reinstall gave the file a new inode while the
  keeper still ran the old one. An update that replaces the whole app (Sparkle, §8.2) also leaves
  running keepers their files.
- **A replay is drawn at the sizes its output was written at.** *Bug fixed (2026-10-23):* after
  a relaunch a shell showed a lone `%` above its prompt. zsh ends each command's output with a
  mark (PROMPT_SP: `%`, spaces to the last column, a carriage return, a space over the `%`) that
  erases itself only at the width zsh was told; the prompt was written at 80 columns, the pane was
  69, and the replay drew all of it at 69, where the spaces wrap and the `%` stays. Every narrowing
  did the same to every prompt kept. The keeper now remembers where in its kept output the size
  changed and sends each stretch after its size (KEEPER.md §2, the Size frame); the emulator,
  which cuts lines on a resize and does not reflow them, so replays exactly what a connected
  client showed. *Evidence:* a keeper started at 80 columns and narrowed to 69 after its first
  prompt gave the `%` on reattach, and none when started at 69; the engine's test
  `TestAReplayIsDrawnAtTheSizesItWasWrittenAt` fails without the change. SiliconDesk's keeper has
  the same gap.
- **Sockets** are in `~/Library/Application Support/SpectaShell/keepers/` (0700), not in a temporary
  folder, which macOS cleans (§5.3 has the evidence). A Unix socket's path may be at most 104 bytes
  on macOS: keeper ids are 16 characters, and a home folder too long for them is an error the app
  shows, never a silent failure. It is the same folder a keeper uses when this Mac is reached as a
  host (§5.3), so a shell started here can be taken over from the iPhone over SSH to this Mac.
- **A keeper whose socket or description was removed makes them again**, within 10 seconds
  (`reachableEvery`) or at once on SIGUSR1, as tmux does with its socket; the folder too, the user's
  own (0700). Without its socket no client can reach a keeper again, though it and its shell run on.
  *Evidence (2026-10-24):* CleanMyMac, offering to remove the "leftovers" of an earlier build moved
  to the Trash during an install, removed the whole `~/Library/Application Support/sdTerm` — the
  same bundle id — and left three shells running that nothing could reach or list (its log: "Removed
  resource … Application Support/sdTerm"). The engine's test
  `TestAKeeperWhoseFolderWasRemovedIsReachedAgain` fails without it. SiliconDesk's keeper has the
  same gap.
- **The shell** is the user's login shell (from the user database, not `$SHELL`, which a GUI app
  does not get), started as a login shell with shell integration injected (SiliconDesk's
  `shellinteg`). The environment adds `TERM=xterm-256color`, `COLORTERM=truecolor`,
  `TERM_PROGRAM=sdTerm` and a `LANG` from the Mac's language and region, which an app launched from
  the Finder lacks.
- **A shell starts from the user's login session, not from whatever started the app or the keeper**
  (2026-10-27, `termhost.TerminalEnv`). Only a login session's variables are taken — `HOME`, `USER`,
  `LOGNAME`, `SHELL`, `PATH`, `TMPDIR`, `TZ`, the locale's (`LANG`, `LANGUAGE` and the `LC_`
  categories by name), `MAIL`, `SSH_AUTH_SOCK`, `DISPLAY`, `WAYLAND_DISPLAY`,
  `DBUS_SESSION_BUS_ADDRESS`, `XDG_*` and the Mac's `__CF_USER_TEXT_ENCODING` — then the terminal's
  own (`TERM`, `COLORTERM`, `TERM_PROGRAM=sdTerm`, its version), the keeper's id and, when it was
  put elsewhere, the keepers' folder; the login shell's profile adds the user's own. *Evidence:* the
  Mac app opened with `open` from a Claude Code session had that session's whole environment, and so
  did every shell it started: Claude Code in one said "inherited CLAUDE_CODE_CHILD_SESSION marker"
  and saved no transcript; iTerm's, cmux's, tmux's and screen's variables came along the same way
  (`TestALocalShellInheritsNoOtherSessionsVariables`). A keeper on a host takes the same rule, so
  the SSH login's `SSH_CONNECTION`, stale once the keeper outlives it, stays out too. *Turned down:*
  a list of variables to drop, which would miss the next program's; iTerm2's `LC_TERMINAL` shows why
  the `LC_` names are taken one by one.
- **What runs in it** — the program in front, the directory, the git branch, the ports it listens
  on (SiliconDesk PROTOCOL.md §7.8) — the keeper reads and reports (§5.3). SiliconDesk reads it from
  Linux's `/proc`; the Mac needs a `libproc` and `sysctl` reader of the same shape, which is new
  code.

### 5.2 A plain SSH shell

The shell any SSH server gives: a session channel with a pseudo-terminal (`xterm-256color`, the
pane's size), `LANG`, `COLORTERM` and `TERM_PROGRAM` offered as environment (servers may refuse
them), then the shell. Resizing sends `window-change`; the exit status ends the pane as a local
shell's does. When the connection drops, the pane keeps its last screen with a line saying so and a
Reconnect, which opens a new shell: nothing on the host kept the old one.

- **Hosts.** The host book is the app's own (`hosts.json`, synced, §6.7), on every device. On the
  Mac, `~/.ssh/config` is read by SiliconDesk's `sshconfig` (Include, `%h`, first value wins) and
  its hosts shown apart on the Hosts page, "read from the file, never written · not synced"; Import
  from SSH Config… copies them into the book (§6.8), and a book host whose address is an alias of
  the file takes the file's settings for it. *Changed from the first plan* (hosts added in the app joining
  the file): the book syncs to devices that have no such file, and the app never writes the
  user's.
- **Logging in**, in this order: what the host allows with `none` (Tailscale SSH), an agent (on
  the Mac, `SSH_AUTH_SOCK` or the host's `IdentityAgent`), the keys in `~/.ssh` (Mac) or named by
  `IdentityFile`, the device key, then keyboard-interactive and password, asked each time and never
  stored. A password login offers to install the device key on the host, with SiliconDesk's
  install script (it replaces the device's retired keys), so the next login needs no password.
- **Host keys** are trusted on first use and a changed key is refused, as in SiliconDesk
  (`KnownHosts.swift`'s rules, OpenSSH's file format). On the Mac, `~/.ssh/known_hosts` is read too,
  so a host the user already trusts is not asked about again; sdTerm writes only its own file.
- **A key never seen for an address but trusted for another is asked about as known** (2026-10-27,
  a review: CalidaLab's Tailscale address asked about the key its public one was trusted with). The
  core looks the key up in the files it checks — sdTerm's, then the user's, hashed names left out —
  and the question names where it is trusted (`HostKeyQuestion.known_as`): "Already known key …
  most likely the same machine, reached by another address". A key trusted nowhere keeps the first
  connection's warning, which keeps its weight by being the rarer. Not finding the key says nothing
  of the machine: one holds several keys and shows each address the type trusted for it, and its
  machine id is read only after the login, too late for the question (§6, the machine id).
- **Agent forwarding is off** unless the user turned it on for that host — `ForwardAgent yes` in
  `~/.ssh/config`, or the host book's switch, which says what it allows — as in OpenSSH. A
  forwarded agent lets that host's root log in anywhere with the user's keys while the connection
  lasts.
- **The forwarded agent holds this device's key too, which signs only once its owner says so, each
  time** (a review of 2026-10-29). What is forwarded is the core's own agent (`sshc/forward.go`):
  the Mac's SSH agent's keys, which sign as OpenSSH forwards them, then the device key, offered as
  "SpectaShell device key (asks on the device)". A signature the host asks of the device key is a
  question to the app (`SignQuestion.forwarded`) naming the host and what the signature is for, read
  from the data — "log in as kennt on another host" (a login's request names the user, never the
  host it logs in to), "sign a git commit or tag" (SSHSIG's namespace), or "sign data" — and the app
  asks Face ID, Touch ID or the device's password on a check of its own (`DeviceOwner.askAlone`):
  never one shared with a login's, else a request timed with the user's own login would be signed on
  the answer to "connect to nas". The owner turning one down takes the key off the connection: it is
  listed no more and later requests are refused unasked, so a host cannot fill the screen with
  checks. The host may not add, remove or lock keys, which OpenSSH's forwarded agent allows. An iPad
  or iPhone, with no SSH agent, forwards the device key alone; until then its switch did nothing
  there. *Why:* a host's root using a forwarded agent unseen is forwarding's known danger; a key
  that cannot sign without the owner's face or finger, which says who asks, closes it for that key —
  Termius and Prompt forward their keys as OpenSSH does.
- **A kept shell gets the agent of the device holding it, through a link that never moves** (Kennt,
  2026-10-29). Forwarding is a connection's — sshd makes a socket per connection, gone with it — and
  a keeper's shell outlives every connection (§5.3), so a variable set as it started would name a
  socket long gone. A shell started with forwarding on (`StartRequest.agent`) has SSH_AUTH_SOCK name
  its keeper's agent link, `<id>.agent` beside its socket (KEEPER.md §5), and the attach of the
  device that takes the keeper over forwards its agent to the relay's channel and points the link at
  the socket sshd made for it (`spectashell-keeper attach <id> --agent`, `keeper.PointAgent`),
  taking it back as it leaves while it is still its own — as tmux users point a fixed SSH_AUTH_SOCK
  at the newest login's. A watcher never forwards: the agent is the holder's. A shell started before
  the switch was turned on names no link, and gets no agent until it is started again. *Turned
  down:* the agent's requests carried in the keeper's own protocol — a new kind of frame both sides
  would have to keep forever, for what the link and sshd already do.
- **Local Network permission.** Since macOS 15 a Mac app needs the user's permission to reach
  machines on its own network (`nas.local`, `192.168.x.x`), as an iOS app does, and the permission
  belongs to the app that started the process: every shell in sdTerm's keepers, and SDCore's own
  connections, are judged as sdTerm. Without it, `ssh nas` typed in a local shell fails with "No
  route to host" — what iTerm2's users met on macOS 15. So both apps carry
  `NSLocalNetworkUsageDescription`, and the first connection to the network asks. Tailscale's
  addresses are not the local network and need no permission. *During development* the permission
  must be given again after every build: it follows the executable's Mach-O UUID, which every code
  change alters, whatever the signing (found on SiliconScope, 2026-09-30); testing against the box's
  Tailscale address avoids the prompt. *To check in M1:* that shells kept by a previous build keep
  the permission after the app is updated.
- **A first hop's "no route to host" that comes at once is tried again for a few seconds**
  (2026-10-27, `sshc.dialAgain`). After an update the permission holds, but the system refuses the
  new build's first connection to the network until it has learned its executable: nehelper logs
  "Local network allowed by preference … but received prompt", clears its cache and lets the next
  one through some 30 ms later. At the first launch of every new build, each restored pane on a
  LAN host failed "no route to host" and waited for Reconnect. The core tries again after 0.25,
  0.5, 1 and 2 seconds, each try in the connection's log; a "no route" that took longer is the
  network's own (no host on the link, after the ARP wait) and is final, as is any other answer. A
  later hop is reached by the one before it, on another machine, and is not tried again.
- **Jumps.** `ProxyJump`, from `~/.ssh/config` or the host book: each next connection is made
  over the previous one's `direct-tcpip` channel. `ProxyCommand` runs a local program, so it works
  on the Mac only; iOS runs no programs.
- **Shell integration** cannot be injected into a plain SSH shell, and the app offers no command to
  install it in the host's startup files: a shell on a host has it when it runs in a keeper (§5.3),
  which injects it as a local shell's is. *Not built:* sdterm's Install Shell Integration, which
  adds a line to the user's startup file — the app edits no shell file (§2, principle 7).
- **The terminals on one host share its connection** (`sshc.Pool`, M2, 2026-10-23). A split or a
  new tab from a pane on a host opens another shell on that host, over the same connection, so a
  second pane asks for no password or code; panes that open while the connection is still being
  made wait for its one login. The connection ends with its last terminal, and one that died is
  dropped at once, so the next pane connects anew.
- **Questions are messages** (§4.2): a host key, a password, a passphrase, a host's prompt and
  putting the device key on a host are `Question`s the app shows as sheets on the pane's window;
  closing the pane withdraws them. A key file's passphrase and the device key's Face ID are asked
  only for a key the host takes: x/crypto asks the host before it signs.
- **A key the host takes that cannot sign stops the login** (2026-10-24): its passphrase turned
  down, or the device key's Face ID turned down or failed. x/crypto (v0.58) counts a signer's error
  as that method failing and goes on to keyboard-interactive and password, so the user was asked a
  password for a host that holds the device key, and then offered to put the key there (the M5
  iPad: the host's log showed the key taking every login until then). The later methods now answer
  with the stop and ask nothing. *Cost:* Cancel on a passphrase does not move on to the next key,
  which OpenSSH would.
- **One owner check at a time, shared by the signatures asked meanwhile** (`DeviceOwner`,
  2026-10-24): a second LocalAuthentication check started while one is on screen failed at once.
  At launch the restored tabs connect to their hosts together; the old iPad Pro asked for GPU Box
  and the MacBook within 0.2 ms, the second host's check failed while the first was scanning, and
  its login went on to a password. Now one Face ID covers the connections made at that moment.
- **Connecting shows how far it has come, and keeps a log** (Kennt, 2026-10-25: "a short animation
  like Termius's while a server connects", and its logs). The core tells the app each step of each
  attempt as it happens (`ConnectProgress`): reaching the host and how long that took, the key it
  presented and whether it is the one trusted, the keys offered and the one taken, what the host
  asked (never what was answered), its banner, then the keeper looked for, put there, started or
  found, attached — or the plain shell opened — and, when it fails, a last line saying why. The
  steps come from `sshc`'s trace (a Prompter that is also a `Tracer`) and the bus's keeper code; a
  pane sharing a connection another pane is making says so instead. While a shell on a host first
  connects, its pane shows the host's tile, name and address over a track of four stages —
  reaching, its key, logging in, the shell — filling as they pass, with the last line under it and
  Show Logs (`ConnectLog.swift`); it shows only after 0.4 s, since a shell back on a connection
  already open is there in milliseconds and a card flashing up would only flicker. The log keeps
  every attempt, dated, its lines with the milliseconds since it began, copyable; a pane that
  failed, lost its connection or is reconnecting offers Show Logs on its state line. *Why the
  core's steps and not a timer:* a bar that only moves with time says nothing about where a slow
  connection is stuck, and the log is what a failure needs.
- **Not saved in the layout.** Nothing on the host keeps a plain shell, so, like a local shell that
  is gone, its pane folds away at the next launch; a lost connection leaves the pane with Reconnect.
  Panes on hosts come back with keepers (§5.3, M3).
- *Found on real hosts (2026-10-23):* x/crypto's `knownhosts` check takes `host:port` and itself
  finds a port-22 host's line by its bare name; given the bare name, every host on port 22 failed
  with "missing port in address". The test server listens on other ports, so only the real NAS and
  GPU box showed it; `TestAHostOnPort22IsFoundUnderItsName` now covers it. Both hosts' sshd refused
  `TERM_PROGRAM` (`AcceptEnv` is `LANG LC_*` by default), as expected; `LANG` and the size arrived.

### 5.3 The keeper on a host

When the user allows it for a host, SDCore puts `spectashell-keeper` there and every new shell on
that host runs in a keeper. It is the keeper SiliconDesk runs on its box (`internal/keeper`), with
its own small `main`:

| Command | What it does |
|---|---|
| `spectashell-keeper start` | Reads a keeper configuration on standard input, starts a keeper (`keeper.Start`), prints its id and exits; the keeper runs on in a session of its own |
| `spectashell-keeper attach <id>` | Copies standard input and output to that keeper's socket, unchanged; the keeper protocol travels through it |
| `spectashell-keeper list` | Prints each keeper's description without connecting to it, with the program in front of its shell read at that moment (`program`, 2026-10-23: two shells in one folder looked the same in Running Shells…) |
| `spectashell-keeper version` | Prints the build, for the installer |
| `spectashell-keeper keep` | The keeper itself, started by `start` |
| `spectashell-keeper page <command>` | *(2026-10-25)* An agent's command to the page beside its shell (§6.1.2) |
| `spectashell-keeper mcp` | *(2026-10-25)* The same commands as an MCP server on standard input and output (§6.1.2) |
| `spectashell-keeper pages-relay <device>` | *(2026-10-25)* Run by the core over an exec channel: passes the device's page commands between its socket on the host and the channel (§6.1.2) |
| `spectashell-keeper builds` | *(2026-10-26)* Prints the builds in use there — of its keepers, and of every program of the user's running from the installer's folder — whose folders the next install keeps |

- **Install**, as SiliconDesk's `SessionInstaller` installs its session: `uname` to learn the
  system and machine (Linux x86_64 and aarch64, macOS arm64 and x86_64), the binary gzipped over an
  exec channel's standard input into `~/.local/share/spectashell/<build>/`, a temporary name renamed
  into place, `version` checked, then a `.complete` marker. Every command is wrapped in `sh -c`, so
  the user's shell does not matter.
  - *The binary is compared before it is kept* (2026-10-29): its SHA-256 on the host (`sha256sum`,
    else `shasum`) must be the app's binary's, or it is removed unrun and the install fails
    (`TestAKeeperThatArrivesDamagedIsNotKept`). A host with neither tool is not refused; the
    keeper's `version` is then the only check. It guards the transfer, not the account: whoever
    can write to `~/.local/share` is that user already.
- **Sockets depend on the host's system.**
  - *Linux:* `/tmp/spectashell-<uid>/keepers/`, tmux's place and SiliconDesk's — not
    `$XDG_RUNTIME_DIR`, which logind deletes when the user's last login ends unless lingering is on
    (off by default on Ubuntu), taking the sockets of shells that must outlive every login
    (SiliconDesk `paths.go`). Each keeper refreshes the times of its socket, its description and
    the directory, so `systemd-tmpfiles` never ages them out; in SiliconDesk the session did that,
    and here there is no session.
  - *macOS:* `~/Library/Application Support/SpectaShell/keepers/`, the folder the Mac app uses for
    its own (§5.1). *Evidence (2026-10-23, macOS 27):* `/usr/libexec/tmp_cleaner` runs daily and
    deletes regular files in `/tmp` not read, written or changed for 3 days, and empty folders —
    sockets are spared, but the descriptions beside them are regular files, and `$TMPDIR` is a
    per-user folder for an app yet unset in an SSH login, so "the temporary folder" is not even one
    place on a Mac.
- **On a Mac, the app's local shells are only the keepers it started** (2026-10-25). A keeper a
  connection to the Mac started — another device's shell there, or the Mac's own reached over SSH —
  lives in the same folder as the app's local shells, and was given back at launch as one: restored
  into a local tab, it attached and took the shell from the device that held it (MacbookPro's Claude
  Code and zsh). Such a keeper runs the program the installer puts in
  `~/.local/share/spectashell/<build>/`, the app's run the app's own, so the core leaves out of its
  own (`Ready.kept`, this Mac's listing) every keeper whose program is under that folder
  (`bus/keepers.go`); keepers started before carry no other mark, and this holds for them too. They
  are listed as the host's, by any device that lists it.
- **The folder must be the user's own**, or no keeper starts: SiliconDesk's `EnsurePrivateDir` comes
  with the keeper — created 0700, then checked with `lstat` to be a real directory (not a symbolic
  link), owned by the user, with no group or other permission. On a shared server another user could
  create `/tmp/spectashell-<uid>` first, or a link there; then sdTerm refuses and says so, rather
  than use it, and `SDTERM_RUNTIME_DIR` names another place. The `keepers` folder inside is checked
  the same way, and descriptions are written 0600.
- **`list` never connects to a keeper**, because connecting takes it over (sdterm.md §2.2, the
  gotcha found in SiliconDesk's tests). Each keeper writes its description — id, program, title,
  directory, started, exited, the build that started it — beside its socket, and `list` reads those.
- **One device at a time.** Attaching takes a keeper over from whoever held it, as in SiliconDesk:
  opening the Mac's tab on the iPad moves the shell to the iPad, and the Mac's pane says that
  another device took it, with a button to take it back. *(2026-10-26.)* Another device may join
  instead, to watch without taking it, and take the keyboard when it wants it (§6.9).
- **A shell found gone says how it ended** (2026-10-26). A keeper leaves word beside its socket as
  it ends (`<id>.end`, KEEPER.md §7): closed, and by which device — every hangup names this one —
  or stopped, left a day after its program ended, or found gone without a word (killed, or the
  machine went down); with its program's exit when it ended first. A listing carries the ends of
  the last 30 days, and a pane whose shell is gone, on a host or on this Mac, says "Closed on
  MacBook Pro at 00:22", "Its program exited with code 3" or that its keeper stopped without a word;
  the connection's log says it too. *Evidence (2026-10-26):* Kennt closed two shells on the Mac,
  and the iPads' tabs said their programs had ended — the only thing a pane could say, since a
  keeper's description went with it and nothing told a closed shell from one whose program ended.
- **A host that refuses this device's login is asked with the listing key whether the shell is still
  there** (2026-10-26). A pane that adopts a shell — restored at launch, taken back, connecting
  again — whose login the host refused lists the host with the listing key, which needs no login
  (below): a shell gone there is told as gone, with how it ended, and the pane
  stops trying; one still running fails as before, its log saying it runs on. A shell found gone is
  not announced as a connection that failed. *Evidence (2026-10-25):* the M5 iPad kept a tab of a
  CalidaLab shell closed elsewhere; root's `authorized_keys` held no key of that iPad and the host
  took no password, so every launch said "Could not connect to root@100.64.0.10" for a shell that
  no longer existed.
- **Builds.** The keeper protocol is version 1 forever and only grows (SiliconDesk `protocol.go`):
  a newer app's `attach` and SDCore talk to keepers an older build started.
- **A build's folder is removed by the next install once nothing runs from it** (2026-10-26) — no
  keeper and no other program: `builds` reads the program of each of the user's processes. Until
  then it was the keepers' builds alone, and devices on one host whose apps are of different builds
  took each other's programs away. *Evidence (2026-10-25):* the Mac's connection to itself ran its
  `attach` and pages relay from its build's folder, its shells' keepers being of an earlier build;
  an iPad of a newer build connected a minute later and installed its own, the Mac's folder went,
  and the Mac's next pane failed with "spectashell-keeper: No such file or directory" while its
  relay ran on from the removed file.
- **A command that finds its build's program gone puts it back and runs again** (2026-10-26). A
  connection installs once, at its first terminal, and the program can still go after that: an app
  of a build from before the rule above, or the user, removes it. Every command line checks the
  program is there and, when not, says so in words of its own and fails; the core then installs
  again (`install.Ensure`, once at a time per connection) and runs the command once more
  (`keeperssh.Program`). The user sees nothing but the shell opening.
- **What runs in the shell.** The keeper protocol grows by one frame, `Info`, sent when it
  changes: the program in front and its process id, the directory, the git branch and the ports —
  SiliconDesk's `paneinfo` and `ports`, which read Linux's `/proc` and now run in the keeper beside
  the shell instead of in a session. An older SDCore skips the frame, as the protocol requires.
- **The folder is where the program in front is, in the shell's spelling when the same**
  (2026-10-29, `paneinfo.where`). SiliconDesk's rule took the folder the shell last reported (OSC 7)
  first, the program's own only without a report. A shell reports at its prompt, so a program
  started on the line that changed folder ran under the folder before: `cd ~/demo/vit-train &&
  python3 train.py` named its desk "ledger-api · zsh 2" after the folder the shell had left, and
  its status line said `~/demo/ledger-api`. The kernel's folder of the program in front (the
  shell's at its prompt) is now the folder; the report is kept as its spelling when both name the
  same folder (a link's name: `/tmp`, a project reached through a link), and alone when the
  program's folder cannot be read (another user's process). On a network share the two are not
  compared, as a stat there can block on a dead mount, and the kernel's folder is taken.
- **The resume command reads a coding agent's record only for that agent's own process.** Claude
  Code's records (`sessions/<pid>.json`) outlive a restart, and a new process given an old record's
  pid — `python`, `vim` — would be offered that conversation; the program must be named claude, or
  lie in Claude Code's npm package (`engine/paneinfo/resume.go`). SiliconDesk's `restart.go` reads
  the record for whatever process holds the pid.
- **Shell integration** is written by the keeper (`shellinteg.Install`, from the binary) and
  injected into the login shells it starts, as in SiliconDesk.
- **After a restart of the host**, no keeper is left; the host's boot id differs from the one saved
  with the layout, and the app asks and reopens as on the Mac (§5.1), with Claude Code's resume
  command typed at the first prompt (sdterm.md §2.3).
- **Where it stops**: logind with `KillUserProcesses=yes` ends every process of a user whose last
  login ends, keepers included, as it ends tmux. The app cannot tell that from any other kill: a
  pane whose keeper is found gone, with no restart and no word left, says "Its keeper stopped
  without a word: it was killed, or <host> shut down" (`PaneLines.ended`), and the user help's
  troubleshooting names `KillUserProcesses` among the causes.
- **Asked once per host** (M3, 2026-10-23). The first connection to a host asks whether to keep
  its shells running there, saying what is put where; the answer is kept per host
  (`[user@]host[:port]`, in the host book) and changed from the host's menu in New Connection.
  The app carries the four host keepers gzipped (Linux and macOS, x86_64 and arm64; 2.5–5.9 MB
  each) in `Contents/Resources/keepers`.
- **A lost link comes back by itself.** A terminal whose link to a keeper on a host is lost keeps
  its pane and says it is reconnecting; SDCore connects again at once, then after 1, 2, 4… up to
  30 seconds, and at once whenever the app asks for a check, attaching the same terminal anew so
  the keeper's replay rebuilds the screen. A connection marks itself ended the moment a read under
  it fails, before its channels are told, so a reconnect never gets the dead one back from the
  pool; connections outlive their last terminal by 10 seconds, so attaching right after a list,
  or a pane replaced at once, logs in once.
- **The layout keeps panes on hosts.** A pane in a keeper on a host is saved with its host, keeper
  and the host's boot; the next launch attaches to it again. A keeper found gone is said so in
  its pane — with Reopen when the host's boot changed (a new shell in the pane's folder, the
  coding agent's resume command typed in), else that the shell ended. A window holding a host's
  pane is never one a restart of the Mac took. Closing a pane whose link is lost hangs its keeper
  up once the host can be reached without asking anything; otherwise the shell runs on there.
- *Checked on the GPU box (2026-10-23):* the keeper installed in 0.2 s over Tailscale, a shell
  started in it, `list` gave the box's boot id, the output came back through `attach`, `Info`
  read `/proc` there, and Hangup left no keeper. In tests, the network dropping under a terminal
  brings it back with its screen (`TestAShellInAKeeperOnAHost`).

**A device lists a host's kept shells with its listing key, which asks no one** (Kennt, 2026-10-25).
Each device has a second key in its Secure Enclave, made without user presence, and puts it in a
host's authorized_keys beside the device key whenever the device key logs in there — except on the
account of a team's host someone else shares (§6.9) — as
`restrict,command="$HOME/.local/share/spectashell/current/spectashell-keeper list"`: OpenSSH runs
that command whatever the key asks, and gives it no terminal, forwarding or files. A quiet listing
with no connection to the host logs in with that key alone; a host that turns it down is not tried
again in the run until the key is put there, since a login refused every half minute is what
fail2ban bans an address for. `current` is the link the installer keeps to the build last put to
use, and the keeper program's listing carries the login's home. *Evidence:* two iPads and a Mac
listed 5, 7 and 7 shells (2026-10-25): the device key asks Face ID at every signature (§4.3), so a
device listed only hosts it had a connection to. Termius, Prompt and the rest ask Face ID at every
login with a Secure Enclave key and show only the device's own sessions; LocalAuthentication's reuse
window is not sure to cover a Secure Enclave key's signature. *Turned down:* one Face ID at launch
kept for listings (a connection dropped on sleep asks again), and the devices sharing what they
listed through iCloud (the shells' last lines would leave the device). Someone with the device
unlocked can read the shells' names and last lines with the key, which the app shows them anyway.

**Every device's listing key goes on a host whenever any of them logs in there with a key** (Kennt,
2026-10-25). The listing keys' public halves sync through iCloud in each device's record (`Device`,
§6.7), and a login with the device key or one of the user's own (`~/.ssh/id_ed25519`, `id_rsa`) puts
every approved device's (§6.7) on the host that is not there yet, each restricted as above; keys
that arrive while such a login is open go on over it at once, since iCloud brings them to the Mac
minutes after launch and its connections outlive that (calidalab, 2026-10-25). So a shell started on
the Mac is listed on the iPad, which has never logged in there with a key of its own. A device's own
key, removed on another, is put back: the device is still there. A device not approved yet, or taken
off the user's hosts, gets its listing key put on by no other device (§6.7). *Evidence:* the M5 iPad
listed no shell on the NAS (2026-10-25): its device key was not on the NAS, so neither was its
listing key, and every other device logged in there with keys the iPad does not have. *Turned down:*
listing keys put on only by the device that made them, which leaves a device without a key login to
a host unable to list it. A listing key is found on a host by its key, not its line's second field
(`sshc/installkey.go`): every listing line starts with the same options, so the second device's key
was taken for the first's and never put on.

### 5.4 The iPad and iPhone in the background

iOS suspends an app soon after it leaves the screen, and its connections with it. A shell in a
keeper loses nothing: on return SDCore attaches again and the keeper replays the screen. A plain
SSH shell is usually gone, and shows Reconnect.

**SDCore learns at once that a connection died, instead of waiting for TCP to give up.** A
suspended app's goroutines and timers simply stop and go on; a connection that died meanwhile can
look alive for minutes. So the app tells SDCore when it comes back to the front and when the network
path changes (Wi-Fi to cellular, from `NWPathMonitor`), and SDCore then sends an SSH keepalive on
every connection and gives each 2 seconds to answer; one that does not is closed, reconnected, and
its keepers attached again. While in front, a keepalive every 15 seconds finds a dead link the same
way. *Target:* a keeper's pane is back within 3 seconds of returning, as SiliconDesk's are; M4 is
not done before that is measured on the iPad. Notifications from a program (a waiting agent, a
long command's end) reach the user only while the app still runs; reaching a suspended iPhone
needs a push service, which stays out of scope as in SiliconDesk (`PUSH-RELAY.md`).


### 5.5 Files: SFTP

**SFTP lives in SDCore's app layer and the terminal uses it first** (Kennt, 2026-10-23). SDCore
speaks SFTP (`github.com/pkg/sftp`, BSD, over the same SSH connection as the shells), and the
terminal uses it where files meet the terminal:

- **Drop to upload.** A file dropped on a remote pane is uploaded, then its path typed, as sdterm
  does with a device file (sdterm.md §2.5): into the user's Downloads on the host
  (`XDG_DOWNLOAD_DIR`, else `~/Downloads`), as AirDrop puts what it receives. A file dropped on a
  local pane on the Mac is only typed.
- **Click to open.** A path a remote command printed (`src/main.py:42`, a name in `ls`), which
  sdterm already finds and underlines (SDTERM-2.md §9.1), is checked with SFTP's `stat` instead of
  SiliconDesk's path query, and opened as the SFTP page opens it (§5.6): text in the text viewer,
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

A file manager for remote hosts follows in M7, made from SiliconDesk's (§5.6).

### 5.6 The file manager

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
  Their widget-tree model and Motif styling are cut, as for the terminal views (§7.2).
- **Hosts, and this device beside them** (Kennt, 2026-10-25; until then hosts only, the Mac's own
  files being Finder's): a host opens from the host book or from a pane ("Open Folder in File
  Manager" on the pane's directory), and this device opens in a second pane beside it, to take
  files between them (§5.6.1).
- **It is the app layer's**, not the engine's (§3.2): files are not the terminal's business.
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
  each, §6.7), as saved forwards do; a host removed takes them. A host of `~/.ssh/config` has none.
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

#### 5.6.1 Two panes, and this device

**The SFTP page shows two places side by side, each a host or this device, and items dragged from
one to the other are copied there** (Kennt, 2026-10-25, after Termius's SFTP page: a host on the
left, "Select Host" or Local on the right). Before it, files went between a host and the device
only through the Finder or Files beside the app — on the iPad a second app on the screen — and
between two hosts only through the device by hand (download, then upload).

- **This device is a place like a host, reached without SSH.** Its Destination says `this_device`,
  and every message of the file manager (ListFolder, FileOp, GetInfo, SearchFiles, ListPlaces,
  MakeThumbnail, ReadFile, WriteFile) works on it as on a host, so the whole of §5.6 comes with it:
  undo, the name-taken question, the Trash, Compress and Extract, Get Info, the text viewer. The
  core's `files.Host` reads and writes through a file system that is SFTP's for a host and the
  device's own (Go's `os`) here, and runs its commands where they can run: a host's exec channels,
  the Mac's own `/bin/sh` (the Mac app is not sandboxed, §1.1). *Turned down:* pkg/sftp's server
  over a pipe in the process, which would have kept one code path for listing and reading, but
  renames over an item already there (`os.Rename`), where the code relies on a rename that fails
  (OpenSSH's); and the device done in Swift, which would have been the file manager written twice.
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
  tar, gzip and bzip2: Go's; another compression is refused and said), with the rules of §5.6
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
  upload is (§5.5); a stop or a failure removes the part written. Modes and times are kept, links
  stay links. A name taken there asks as any copy does (§5.6), its Replace putting the item there
  in that place's Trash. Both places need SFTP (the device has its own).
- **A copy between places says how far it is** (FileOpProgress: bytes done of the bytes counted
  first, and the item on its way, every 0.25 s), in the status line with Stop. Two panes on one
  host copy there, as a drop within one pane does, never through the device.
- **The second pane is the Mac's and the iPad's**, opened from the path bar (Split) and closed
  there; it starts as Termius's "Select Host": this device first, then the book's groups and hosts.
  Each pane is a FilesModel of its own with its history in the app's one. The iPhone keeps one
  pane, its screen holding one list: this device is in its host list. The panes are
  the window's while it is open, as the one pane is: what a file manager shows is not saved.
- **The places in the sidebar are the focused pane's** (§5.6): a click in a pane makes it the one
  the sidebar, the path bar's menus and the Edit menu act on.

### 5.7 Port forwarding

**A port of a host opens on the device, over the host's SSH connection** (design ROUND3.md §5,
built 2026-10-23, `core/internal/bus/forwards.go`): connections to `127.0.0.1:<port>` here go to
`localhost:<port>` on the host (`ssh -L`), so ComfyUI's 8188 or TensorBoard's 6006 on a GPU box
opens in this device's browser. A forward starts from a pane's Info panel, from a port in its status
line, from New Forward, or with the host's first connection for a saved one.

- **Only 127.0.0.1 is listened on.** The port is the user's; sdTerm runs no network service of its
  own (AGENTS.md), and a forward offered to the network would make it one.
- **The connection is the pool's, shared with the host's terminals**, so a forward asks nothing a
  pane has not asked. It is held while the forward runs; each connection through it takes the
  pool's client again, quietly, so after the network dropped it comes from a new connection, and one
  that would need the user fails that connection rather than ask.
- **Its number here is the host's when free, else the next free one** (at most 20 on), said in the
  list ("6006 was in use here"); a port the user names is that one or none.
- **A connection nothing on the host takes is said while the forward runs**, and the next one made
  clears it: the forward stays, as the program there may be about to start.
- **Saved forwards belong to their host and sync with it** (§6.7): host, both ports, what listens
  there, and whether it starts with the host's first connection on each device. A removed host
  takes its forwards.
- **On the iPad and iPhone a forward runs only while the app is on screen.** iOS suspends an app
  away from the screen and its listening sockets with it; the app stops its forwards when it goes
  to the background and starts them again, at the ports they had, when it comes back, and the list
  says so in a banner.
- **On the iPad and iPhone, Open in Browser opens Safari inside the app** (SFSafariViewController,
  Kennt, 2026-10-23). Safari itself put the app in the background, which stopped the forward: on the
  M5 iPad, ComfyUI's page gave its title and stayed empty, its scripts and WebSocket cut off. Safari
  inside the app keeps the app on screen and keeps Safari's downloads, image saving and uploads; a
  web tab of the app's own (WKWebView) would have to build those again. Safari beside the app in
  Split View or Stage Manager works too, as the app stays on screen. A page beside a shell, in a
  pane of its tab, is the app's own web view (§6.1.1).

### 5.8 Telnet and serial ports

> Decided with Kennt on 2026-10-27; built 2026-10-29: the telnet protocol and link >
> (`engine/telnet`), the console bridge and serial port (`engine/host/console`),
> spectashell-keeper's > `serial`, `telnet` and `serial-ports`, the core's opening of them (a
> program's first word > `spectashell-keeper` is the keeper program of the machine,
> `hostkeeper.Itself`; OpenTelnet), the host > book's connection kinds and the app's editor, cards
> and pane controls. Not yet tried on a real > adapter; the iPad's USB adapters wait for Apple
> (below).

**Telnet, on every device** (Kennt, 2026-10-27). Console servers (Opengear, a Cisco terminal
server), network labs (GNS3, EVE-NG, CML, whose devices' consoles are telnet ports) and devices
without SSH speak it, and the Mac has had no `telnet` command since macOS 10.13. `engine/telnet` is
the protocol as a codec — ECHO and SUPPRESS-GO-AHEAD the server's, TERMINAL-TYPE (XTERM-256COLOR)
and NAWS ours, TRANSMIT-BINARY when asked, everything else refused, a request answered only when it
changes an option's state, so two sides never loop — and a terminal's link over TCP (`Link`).

**A serial port is a program a keeper runs on a Mac or Linux host, not a link of the app** (Kennt,
2026-10-27). `spectashell-keeper serial` holds the port where a shell would be, so a board's console
stays open with the app closed, its output is replayed to whoever opens it, and it is listed in
Running and watched as any kept shell is — and an iPad or iPhone opens it on the Mac the cable is
in, or on a Raspberry Pi in a lab. *Turned down for now:* a USB adapter plugged straight into an
iPad, which needs a DriverKit driver per chip (FTDI, CP210x, CH340, CDC-ACM), Apple's USB transport
entitlement, and an M-series iPad; planned, once Apple grants the entitlement.

**A telnet session runs in a keeper where there is one, and as the app's own link where there is
not.** On the Mac a telnet host opens in a local keeper, as local shells do
(`spectashell-keeper telnet`), so it outlives the app; through a host with a keeper it runs there,
which reaches a lab network only that host reaches; on an iPad or iPhone with no host to go through,
the app connects itself (`telnet.Link`), and the session ends with the connection, as a plain SSH
shell does.

- **The bridge** (`engine/host/console/bridge.go`) copies between the keeper's terminal, put in
  raw mode so Control-C and every byte reach the board, and the port or the telnet connection. The
  port is opened raw at any whole speed — macOS's `IOSSIOSPEED`, Linux's termios2 `BOTHER`, as an
  ESP32's 921600 is no standard speed — with the framing (8N1 and the rest) and flow control asked
  for, and held exclusively (`TIOCEXCL`).
- **Release Port, Reopen Port and Send Break are the app's buttons, sent in band:** a private OSC in
  what the app types, `ESC ] 7503 ; release BEL` (and `reopen`, `break`), sent whole in one write
  and looked for within one read, so an Escape typed alone reaches the board at once. Released, the
  port is closed and typing goes nowhere, so a flashing tool (esptool, `idf.py`) can take it; the
  session and its output stay. *Turned down:* a keeper protocol frame for it, which would add to
  KEEPER.md for what only this program does.
- **A Mac stays awake while a serial console is open** (Kennt, 2026-10-27): the command holds an
  idle-sleep assertion (`caffeinate -i -w <pid>`), since a sleeping Mac's adapter drops what the
  board says meanwhile. A closed lid still sleeps; the app says when it holds the Mac awake.
- **The adapter unplugged ends the program**, saying so, with a failure; the server closing a telnet
  session ends it with 0, as a shell's logout.
- **Telnet is cleartext, and said to be.** A telnet tab and host are marked as not encrypted
  wherever they show, and a password saved in the Keychain is never typed into one by the app.
- **A console is a host of the book** (`SavedHost.connection`: ssh, telnet or serial), synced as
  any host, with a serial port's settings and where it runs: `through`, a host of the book, or
  `throughMachine`, the Mac it was made on as its machine digest (`Ready.machine`, as hosts are
  named), so an iPad opens that Mac's port through the book's host seen to be that machine
  (`ConnectModel.consoleRoute`); with none, the iPad says to add the Mac as a host. Its panes know
  it by their keeper's origin, the console's host, so Reconnect runs an ended console again rather
  than a shell, and the ⋯ menu has Release Port, Reopen Port and Send Break.
- **A port is held two ways** (2026-10-29): `flock`, which a second console and pyserial's exclusive
  open respect, and `TIOCEXCL`, which the serial drivers enforce for every other open. *Evidence:*
  macOS's pseudo-terminals, which the tests stand in for adapters with, ignore `TIOCEXCL` (a second
  open succeeded), and take standard speeds through termios only, not `IOSSIOSPEED`, so a standard
  speed is set with termios and only another one with `IOSSIOSPEED`.
- **A host's ports are listed by its keeper program** (`ListSerialPorts`,
  `spectashell-keeper serial-ports`), when the editor's button asks — it takes a login there, which
  may ask for a password, so it is not made as the editor opens; the Mac lists its own from `/dev`.
  A console names itself with its terminal's title (the port, the server) as it starts, and Running
  names it by that title, its program being the keeper program itself (`RunningShells.shown`).
- **Ports on Linux** are listed from `/dev/ttyUSB*`, `/dev/ttyACM*`, `/dev/serial[0-9]`, the board's
  UARTs, named by `/dev/serial/by-id`; the legacy UARTs every PC lists whether present or not are
  left out by their type, 0 when no UART answers at the address (as setserial reads it). Opening
  one needs the `dialout` group, which the error says. *Evidence (2026-10-29):* the GPU box (Linux
  6.x) listed all 32 `ttyS`, whose devices sit on the serial-base bus, not the platform bus
  pyserial's rule looks for; by type, none — it has no serial port.

## 6. The app

The look is the platform's (AGENTS.md): what sdterm drew as Motif — its menu bar in the window, the
scroll bar, the find bar, Terminal Options in the Style Manager — becomes the platform's own menu
bar, scroller, find interface and Settings. What sdterm *does* stays: its commands, their keys,
and the rules behind them (sdterm.md §2.3).

**The screens follow the design handoff in `Docs/design_handoff_sdterm_app/`** (Kennt,
2026-10-23): a sidebar (Hosts, Running, SFTP, Snippets…), a Hosts view of running shells, groups
and host cards, a terminal with a right-hand panel (Snippets, History, Info), and a status line;
the platform's controls with sdTerm's own colours (its tokens, dark and light), and two signal
colours only — tint for a shell alive in a keeper, amber for one waiting for the user. Where the
handoff and this document disagree on behaviour, this document wins. Settled with Kennt the same
day, against the handoff's round 2:

- **A window's first tab is the sidebar's page, always there** (§6.1): Hosts, or the page the
  sidebar shows, then the terminal tabs, each with its host's tile, its title and its marks. The
  app opens on it (Kennt, 2026-10-24), the restored tabs behind it (`WindowModel.restore`; the iPad
  and iPhone opened on the last tab in front until 2026-10-25). Until 2026-10-25 the Mac's tabs were
  the system's window tabs, Hosts an ordinary one of them, closed like the others; §6.1 says why
  they are the iPad's strip now.
- **Running is a line per machine, opened to its shells** (Kennt, 2026-10-29). A line names the
  machine — the book's host the shells are named after, else the place ("this Mac") — how many
  shells run there and how many wait or need the user, with the dot of the most pressing one; open,
  it shows those shells' cards, named by their folder — the project ("sdterm", "ktop") — with what
  runs in them under it, small, the machine said above. Lines needing the user come first and open
  by themselves; one the user opened or closed stays so on the device (`RunningGroupChoices`,
  UserDefaults) until it asks more than when they chose. *Why:* a card per shell grew to a dozen for
  a user who keeps a shell per project, and one line per server with no cards would hide the one
  shell of five that waits (a brainstorm of 2026-10-29).
- **A card's title is its project, what runs its small print** (a review of 2026-10-29). Named by
  what runs, five cards of Claude Code all read "claude --resume …" in bold, the session's UUID
  after it, which means nothing to a person; the folder's last name tells them apart at a glance.
  What runs is said under it, its id-like arguments left out (a UUID, twelve or more hex digits
  with a digit among them: `RunningShell.readable`); a shell with no folder known keeps what runs
  as its title.
- **A host shared with a team says so on its card** (a review of 2026-10-29): the people symbol and
  the team's name, its group's, tinted, with whose team it is and "view only" in its tooltip
  (`TeamMark`); on its group's own page the symbol alone, the heading naming the team. Until then
  only the group's card and page said it, and two hosts of the Team Test group looked like any
  other in the Hosts list.
- **Running is set in under Hosts in the sidebar** (Kennt, 2026-10-25): it is a section of the Hosts
  page, and level with the other rows it read as a page of its own, so it was tapped as one.
- **Running's dot says whether a shell runs or waits** (Kennt, 2026-10-27: green with nothing
  running): grey with none, green with some, amber while one waits for the user — the colours of a
  tab's marks and the bell (§6.5). Which device holds a shell is its card's to say. *Turned down:*
  amber for shells all held by other devices — the app's amber means "wants you", a shell held
  elsewhere is how the app is used, and most run held by no device at all.
- **A shell elsewhere waits while its program says it is blocked** (a review of 2026-10-29: a Claude
  Code waiting was amber on its tab and green in Running and on its machine's closed line, which
  therefore never opened by itself). Waiting was known only for a pane here (§6.5); now each keeper
  writes what its program says it is doing — its OSC 7501 status, as the keeper's own emulator
  reads it — into its description (KEEPER.md §4, `status`), and a listing carries it
  (`KeptTerminal.status`), so every device marks the shell amber, its line opens and the sidebar's
  dot is amber. Waiting comes before held by another device. Whether the user looked is the pane's
  device's to know, so elsewhere the shell stays amber until the program is answered. A status
  ends when the shell is back in front, as a session ends it on a pane (`EndActive`): the keeper
  reads what runs while its program says it works or waits, with no client too, so a program that
  ended without clearing it, in a shell without shell integration, leaves no amber behind. A
  notification a pane has not seen stays this device's, since the keeper does not know who saw it.
- **A shell that needs the user is red, with a mark of its own, and every dot says in words what it
  means** (a review of 2026-10-27). Red, before amber: a pane whose link to its keeper ended for
  good, not taken over by another device — Running left it out until then, so a shell in trouble
  vanished from it; a pane reconnecting for over a minute, its host not reached
  (`TerminalSession.stillTryingAfter`, `TerminalHandle.stillTrying`) — a remote link is tried again
  for good, every 30 seconds at most, so it never ended and a host down for an hour stayed grey; and
  a kept shell whose program a crash signal ended (SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGSYS,
  SIGTRAP, SIGKILL). A pane reconnecting for less than a minute is grey, "reconnecting…": every pane
  passes through it as a Mac wakes or the network changes, and comes back within seconds, so red
  would light at each and soon be ignored. A lost or unreached shell's card has Reconnect, as its
  pane does: getting it back is what the user wants first. A card's action (Reconnect, Remove) lies
  over the card, not inside its button, where it was no button of its own to VoiceOver and pressing
  it pressed the card; the card's state then goes to its second line, so the host's name stays whole
  ("this Mac" was cut to "t…"). The red dot carries "!" (the sidebar's is
  `exclamationmark.circle.fill`), since red and green are the pair most often told apart badly. The
  sidebar's Running row has a tooltip and VoiceOver value saying it ("1 connection lost, 1 waiting
  for you, 2 running", `RunningShells.summary`), each Running card's dot a tooltip of its own, and a
  host card's keeper badge one saying it keeps shells. While the dot is red, the shells waiting
  behind it are counted in amber before the row's count (`RunningShells.waitingBehind`), so one
  waiting is not lost behind one in trouble. *Why words:* the green dot is two things on one page —
  a host card's keeper badge (the handoff's README: the host keeps shells) and a Running card's
  running shell, the same green in the same place — and the review read them as "the host can be
  reached" and "the shell is well". *An exit code is no crash:* bash exits with its last command's
  status, and the GPU box's 16 ended keepers held 0 and one 130, all from ordinary closes
  (2026-10-27); SIGHUP and SIGTERM are how a shell is closed. SIGKILL counts: a keeper whose Stop
  kills its program ends with it and is listed no more, so a kept shell killed is the system's doing
  — the OOM killer's. Checked on the Mac that day: a local keeper killed turned the row red, "1
  connection lost", its card stayed with Reconnect; `kill -SEGV $$` made a red "ended · SIGSEGV".
- **Shells alike are told apart, and ended ones go together** (a review of 2026-10-27: two cards
  read "this Mac ~", two tabs "kennt"). Running cards that would read alike — one host, the same
  program, the same folder — are numbered from the second on by their ids, "this Mac · 2"
  (`RunningShells.numbered`), so a number stays with its shell. Tabs of this device alike are told
  apart as a host's are (§6.1, A tab can be named), by what runs, then the folder, then a number,
  and a word a title says already is not said again. Ended shells stay to be seen until removed, or
  until their keeper goes by itself a day after (KEEPER.md); Running's heading offers Remove Ended
  (n) when two or more are there. *Turned down:* the last command in a title, which changes at every
  command and is on the card already.
- **A wider window gets more cards in a row, not wider cards** (Kennt, 2026-10-25: on a wide Mac the
  three columns of the handoff's README §4 grew without end). A card of the Hosts page's grids is
  255 to 360 points wide, the columns as few as keep it at most that; the handoff's window still
  gets its three (`HostsView.columns(for:)`).
- **Each thing once on the Mac** (a review of 2026-10-25): a library page's title is the strip's
  page tab and the sidebar's row, so the page draws only what it holds as its first line (the
  iPad draws its title too; `PageHeading`; while the Mac's tabs were the system's, the window's
  title and subtitle said both, and the page nothing); a host card says its kept shells before
  its address, which stays; Known Hosts names
  the book's hosts beside a trusted key and shows the user's known_hosts by host; Keys shows a key
  in `~/.ssh` and the agent once, with both places.
- **A full-screen program's Running card shows its title, not its last lines** (2026-10-25): an
  agent's or an editor's last lines are a piece of its interface (Claude Code's showed the borders
  of its input box), so a keeper says when the alternate screen is on and the title the program set
  (KEEPER.md §4, `full_screen`, `screen_title`), and the card shows that title.
- **A command typed with the Korean input on is offered back as its keys** (a review of
  2026-10-25; History held `ㅣㄴ`, which was `ls`): when the shell did not find a command (127) whose
  first word is Korean, a line under the pane offers it as the Latin letters its keys carry on the
  two-set (두벌식) keyboard, `HangulKeys`, with Run. Only then: a warning while typing would catch
  Korean meant as Korean (`echo 안녕`, `cd 문서`), and a command found is never second-guessed.
- **A narrow table keeps its names readable** (2026-10-25, two panes on the iPad, §5.6.1): the
  file table drops the columns that leave the name under 180 points, permissions first, then the
  size, then the date (`FilesColumns.columns(fitting:gap:)`), on the iPad and, since a review of the
  Mac's two panes the same day ("Calida...Brain"), on the Mac. A half's path bar is laid out before
  its search field, which takes what is left down to 96 points, and a path longer than its room
  scrolls to its end, so the place's name and the folder shown are not cut (the iPad's read
  "This iPa", 2026-10-25). The Mac's sidebar is the handoff's 220 points at its narrowest; at 200 a
  scroller's room wrapped "Port Forwarding" and cut the sync line.
- **The Mac's sidebar size is SpectaShell's own setting** (Settings › Colours › Sidebar): Automatic
  takes the system's (System Settings › Appearance › Sidebar icon size), read from AppKit — a source
  list's row measured — and again when it changes; Small, Medium and Large are the system's sizes of
  those names for SpectaShell alone. On macOS 27 they are 11 points in 24-point rows, 13 in 32 (the
  system's default) and 15 in 40 (the iPad's own). The sidebar is drawn by sdTerm, so it followed no
  setting and had 13 in 30, small beside the iPad (Kennt, 2026-10-24); the system's setting alone
  would change every app's sidebar to make SpectaShell's larger, and SpectaShell's must change on
  its own (Kennt, 2026-10-25).
- **Every Running card shows its shell's last lines**, wherever the shell is open: a pane's here,
  and elsewhere its keeper's, which draws the output with the engine's emulator (no history) and
  writes the screen's last four lines into its description at most every 2 seconds when they changed
  (KEEPER.md §4), read with the listing. *Decided (Kennt, 2026-10-25):* the cards were tall with a
  screen for shells open on this device and short boxes for the rest, which read as two kinds of
  thing; an emulator in every keeper had been turned down for this one preview, and its cost is the
  emulator reading the output the program writes, which the app does for every open pane anyway. A
  keeper started before it never has lines: its card is short wherever the shell is not open. A
  shell is listed once, whichever name found its host: the book's "GPU Box" and ~/.ssh/config's
  "gpu" are one machine, and the Mac listed each of its shells twice, 13 for 7 (2026-10-24); a
  keeper is one by its id and its host's boot, under the book's name. Every device lists every host
  whose shells the user keeps: with the connection it has there, else with its listing key (§5.3),
  which asks no one; a host the listing key is not on yet, and that needs Face ID, is listed once a
  pane has connected to it. A host leaves its group from its menu (Move to Group) or by being
  dropped on the group page's way back, as it joins one by being dropped on the group.
- **A host is edited in a panel beside the hosts** (the Mac, and the iPad at a regular width; a
  sheet on the iPhone), as Termius edits one (Kennt, 2026-10-25: the sheet in front of everything
  was the weaker way): the address first beside the host's tile, which follows what is typed;
  General, SSH, Shells and Appearance in cards of fields with their icons; Save, and Connect, which
  saves and opens the host. A new host's card shows among the hosts as it is typed. There is no
  password field: a password is never kept (§5.2).
- **A host's card continues the shell kept there**, rather than starting another (Kennt, 2026-10-25:
  "the MacBook's lid closes, the work goes on on the iPad"): with one shell running there, its tap
  brings that pane forward on this device or takes the shell over from the device that holds it, as
  its Running card does; with several, it asks which to continue, or to start a new one; with none,
  it opens a new shell. New Shell stays in the card's menu. A tap opened a new shell every time, and
  the iPad, taking up the NAS where the Mac left it, started a second shell there beside the first.
- **An ended shell is removed from Running by the user** (Kennt, 2026-10-25): its card says how it
  ended and offers Remove (and the context menu, a swipe on the iPhone), which ends its keeper —
  RemoveKept, logging in to the host as opening a shell there does, or on this Mac directly. A
  keeper keeps an ended shell a day for someone to see its end (KEEPER.md §2); one the last device
  left without seeing showed on every device as an orphan until it ran out (2026-10-25, on the GPU
  box). The core removes only a shell that ended; one that still runs is closed from its pane.
- **Each device has a name of the user's** (Settings › This Device; Kennt, 2026-10-25): the one
  keepers are told hold their shells, the one on its key's line in hosts' authorized_keys, the one
  at the sidebar's foot. Left empty, an iPad or iPhone takes its model's name ("iPad Pro 11-inch
  (M5)", from Xcode's device types by `scripts/make-device-names.py`), a Mac its own. iPadOS tells
  an app only "iPad"; the user's own device name needs an entitlement Apple grants on request, which
  Kennt chose not to wait for. A new name reaches the core at once (SetDeviceName) and every keeper
  attached from then on; a key's line on a host keeps the name it was put there with.
- **A device tells keepers its id with its name**, and knows the shells it holds by the id
  (`client_id`, KEEPER.md §3): iPadOS tells an app only "iPad" for its name, so each of two iPads
  took the other's shells for its own and showed them "at prompt" (2026-10-25). The id is made once
  and kept on the device; a shell held by another device of this one's name reads "on another iPad".
  A keeper told no id, from before, is still known by the name.
- **The Mac lists its own kept shells in Running**, from the keepers' folder (ListKept.here): no
  login and nothing to ask, under "this Mac", and opened by adopting the keeper as a pane. A local
  shell not open in a pane — one another device started through a host of the book that is this Mac,
  whose keepers share the folder (§5.1) — was listed nowhere (2026-10-24). That host's listing finds
  the same keepers, so this Mac's listing comes first, with its boot written as the keeper program
  writes a host's (`engine/host/hostboot`; the app's `BootID` wrote the microseconds without their
  leading zeros).
- **A host's kind is what it is seen to be, beyond its system**: on connecting, besides `uname -s`,
  SDCore runs a probe in sh (`platformProbe`, hosts.go) that names a container (`/.dockerenv`), a
  NAS (Synology, QNAP, Unraid, OpenMediaVault, TrueNAS), a router (OpenWrt, EdgeOS, pfSense,
  OPNsense), a Raspberry Pi (its board model), a GPU server (an NVIDIA device) or a cloud machine
  (its firmware's vendor), in that order, and the kind follows it while the user leaves it
  automatic. A host not in the book (~/.ssh/config's) is remembered as seen on this device.
  *Evidence (2026-10-24):* the family NAS said only "Linux", so its tile said L, as the GPU box's
  did; the probe names them "nas" and "gpu" over SSH. A kind a later build adds reads as automatic
  in an earlier one, not as a host that cannot be read.
- **A host's tile shows its kind's icon, in the kind's own colour**: macOS, Linux, GPU server, NAS,
  router, container, Raspberry Pi, database, cloud, Windows and Other, drawn for sdTerm
  (`scripts/make-host-icons.py`, into `HostIcons.xcassets`) as pictures of the things — a laptop, a
  rack server, a graphics card, a box of drive bays, a router with antennas, a cube, a board with
  pins, a cylinder, a cloud, a monitor, a prompt — never a brand's logo (Apple's guideline 5.2.5
  forbids its own; the others are trademarks). No two kinds share a colour, and none is near the
  tint's green, which the keeper badge and the running dot use. The tile had the kind's letter (L,
  M, N…, or the host's first letter for Other), which no one could read (Kennt, 2026-10-25). On a
  tile of 18 points or less (a tab's) the icon takes 62% of it, else 55%, so its inner lines do not
  run together. A Running card shows its host's tile too, the shell's state as its badge.
- **A host's tile shows its operating system's logo**, as Termius shows them (Kennt, 2026-10-25): a
  host whose system has a logo has it as its whole tile, on the brand's colour, whatever its kind; a
  host whose kind the user chose keeps that kind's icon and wears the logo as a badge at its top
  right, and one whose system has no logo (Synology) keeps its kind's icon. A Mac seen before the
  probe is known by `uname -s` alone. A first version kept the kind's icon for GPU servers and NAS
  boxes, with the logo as a badge, and the logo was what Kennt looked for (2026-10-25). SDCore's
  probe reads the system — /etc/os-release's ID, or a NAS or hypervisor system by its own files —
  and the app keeps it with the host, synced. The logos are Simple Icons' (CC0 1.0, §8.1), kept in
  `client/Icon/OS/`; CC0 frees the drawings, not the marks, which stay their owners' and are shown
  only to say what a host runs. Apple's logo stands for macOS there too, at Kennt's word, though
  Apple's guidelines keep its logo out of apps: if App Review objects, the macOS entry leaves the
  table and the laptop alone shows a Mac. Synology's and QNAP's logos are their names written out,
  unreadable in a badge, so those systems show none. Simple Icons writes an arc's flags run
  together, which CoreSVG misreads, so the script spells every path out.
- **A host whose shells are not kept says so, before it is clicked** (Kennt, 2026-10-25: the
  MacbookPro card opened a plain shell, and only a missing check mark in its menu told why). Its
  card reads "not kept" before its address, faint, as a host keeping shells reads "2 shells kept";
  the host menu's choice says what it does — Keep Shells Running, or Stop Keeping Shells — rather
  than a check mark (`KeepShellsButton`); and a plain shell's status line says "plain SSH on
  MacbookPro · ends with the connection" where a kept one's says "keeper on GPU Box". A host not
  asked yet says nothing: its first connection asks.
- **A Running card is titled by its host**, its name or, for a host not in the book, the name or
  address it was reached by; under it what runs there, unless it is the shell at its prompt, its
  folder and how long it has run. Which server a shell is on matters more than that it runs bash
  (Kennt, 2026-10-25).
- **The Mac's pages carry the iPad's headers** (Kennt, 2026-10-25: "one with the iPad, which uses
  the green"): Hosts has the search field that takes user@host and the green New Host button at its
  top, as the iPad's has and as Termius puts its connect field first, and every other page its own
  search and button; the sidebar's toggle, drawn in the green, is in the sidebar's header (the
  window has no toolbar since 2026-10-25, §6.1). The toolbar's search and "+" had been the Mac's
  own way, which made the two apps look like two.
- **The Mac's sidebar has the iPad's colour** (`side`), not the system's sidebar material the
  handoff asked for, which took the desktop picture's colour and made the two apps look different
  (Kennt, 2026-10-25).
- **The screens round 2 did not draw** — the host editor with kinds and groups, snippets, keys,
  known hosts, port forwarding, history, the questions, the panes' states, Settings, the trial and
  purchase — are asked of the designer in `Docs/design_handoff_sdterm_app/ROUND3_REQUESTS.md`, and
  built as they come; a sidebar row is shown only once its screen exists.

**Round 3 (`ROUND3.md`) is the design to build** (Kennt, 2026-10-23), with these settled against
it the same day — what it shows that the app did not know, and what it cannot know:

- **A keeper says who holds it and how its program ended.** Its description grows (KEEPER.md §4):
  whether a client is attached, that client's name (the device, sent in Meta as `client`), and the
  program's exit code. So a Running card says "on Mac", a taken-over pane says which device took
  it, and an ended shell says "exit 0". The protocol only grows, as it always does.
- **A trusted host key records when and on which device it was trusted**, in its synced record
  (§6.7); the known_hosts line has no room for it. Keys trusted before carry neither.
- **The device key's hosts are recorded on the device** when sdTerm puts it in a host's
  authorized_keys, and so is where an earlier key was taken out, for the Keys screen.
- **A refused host key is recorded on the device** (host, time, both fingerprints), for Known
  Hosts' banner, until the user forgets the old key or the host presents the trusted one again.
- **History is kept on the device only**: the commands shell integration marks in panes open on
  this device, for 30 days, with Clear History. It never syncs: a command line can hold a token.
- **The keep-shells question names no system or size**: it is asked before connecting, when the
  host's system is not known. It shows where the keeper goes and that shell files are not changed.
- **A connection's detail names only what sdTerm knows**: the account, and the hosts it goes
  through; not the network under it (round 3's "via Tailscale").
- **The colour schemes keep the terminal's own names** (Automatic, Basic Dark, Basic Light, CDE,
  Solarized Dark, Solarized Light), drawn as round 3's swatches.
- **A group may name a host to go through**, which its hosts use when their own Through is empty.
- **Saved port forwards sync through iCloud** with the hosts they belong to (§6.7).
- **The colours are tokens in Swift** (`SDColors`, dynamic for light and dark), not an asset
  catalog: one reviewed file, the oklch values converted exactly once, and the tile hues computed
  from the formula rather than stored per hue. They are Display P3 colours, as a browser draws the
  design's oklch on these devices' screens: the tint and the red lie outside sRGB, and clipping
  them shifts their hue.

*Phase 1 built 2026-10-23* (`client/sdTerm/Shared/Design`, `HostsView.swift`, `HostEditorSheet.swift`,
`AppSidebar.swift`, `PaneLines.swift`, `Dialogs.swift`; the Mac's `MacChrome.swift`,
`HostsWindowController.swift` (since 2026-10-25 `MacWindowController.swift`), `MacDialogs.swift`;
the iPad's `WindowView.swift`): the colours, the
sidebar (Hosts and Running), the Hosts view with both kinds of Running card, groups, host cards
and `~/.ssh/config`'s hosts, the host and group editors, the dialog and every question in it, the
state, status and transfer lines, the tab tiles and dots, and Running Shells…. The Hosts view
replaces New Connection. Its Running section lists hosts quietly (ListKept.quiet): showing it
never starts a login, so a host that needs the user shows its shells once a pane connects to it.
The screens are checked against the handoff by pictures drawn in the Mac app's tests
(`ScreenSnapshots.swift`, with `SDTERM_SNAPSHOT_DIR` set), since a preview of the iPad app timed
out and running the Mac app would take over the user's own shells.

*Phase 2 built 2026-10-23*: snippets, the terminal's right-hand panel, Keys and Known Hosts —
sdTermKit's `Snippets` (`SnippetBook.swift`), the app's `SnippetsModel.swift`, `SnippetsView.swift`,
`SnippetEditorSheet.swift`, `TerminalSidePanel.swift`, `CommandHistory.swift`, `KeyRecords.swift`,
`KeysView.swift`, `KnownHostsView.swift`, the Mac's `SnippetsMenu.swift`, and the core's
`sshfolder.go` and DeviceKeyInstalled. Settled while building it:

- **A snippet names its hosts by the app's host id**, so renaming a host keeps its snippets; a
  host of `~/.ssh/config`, which has none, by its alias. No hosts is every host. A host removed from
  the book is taken out of the snippets that named it, so none names a host that is gone. sdterm's
  snippets named hosts as text (SiliconDesk's `snippets.go`), which a rename broke.
- **The library's order is a number per snippet**, and a snippet dragged between two takes one
  between theirs: a move changes one record, so two devices reordering different snippets do not
  overwrite each other; when two numbers meet, every snippet is numbered again. Groups are names,
  shown in the order of their first snippet.
- **A snippet is sent as one paste, then Return when Run and it says so** (sdterm.md §2.12), from
  the right-hand panel, the Snippets menu (Mac and iPad, the first nine with Control-Option-1 … 9),
  and the key row's { } key.
- **The right-hand panel is the Mac's inspector**: the split view's own, toggled from the tab
  strip's last button and View ▸ Show Side Panel (Option-Command-I), 310 pt wide. On the iPad it
  sits beside the panes when the window is wider than tall, toggled from the tab strip. Its
  History is the pane's shell's commands as shell integration reports them ended; Info is the
  keeper's Info frame. A port's Forward waits for Port Forwarding (phase 3).
- **History is kept by shell, not by pane**: a command is recorded under its keeper's id, the same
  after a reconnect, on another tab or after a relaunch; a plain shell's under its terminal, for the
  run. It is the device's only (`history.json`, 0600, 30 days, at most 10,000).
- **When and where a key was trusted** is stamped by the app when a key appears in the core's list
  after its first and did not come from another device (`key-trust.json`); one from another device
  brings its own. The core's first list and keys trusted before carry none.
- **The device key's hosts and refused keys are the device's** (`key-records.json`, 0600). The core
  tells the app when it put the device key on a host (DeviceKeyInstalled); the same script took the
  device's earlier keys out there, so each is marked removed from it. A refused key stays until the
  user forgets the old key for that host, here or on another device, or a connection to the same
  place opens again. The device key's record keeps when it was made and when each earlier key was
  replaced; a key from before takes its Keychain item's creation date.
- **The user's own `~/.ssh` is read by the core and never written** (ReadSSHFolder): its public
  keys, the agent's (SSH_AUTH_SOCK), and known_hosts, a hashed host shown as hashed. On the iPad and
  iPhone there is none.
- **The Mac's first tab shows the sidebar's pages** — Hosts, Snippets, Keys, Known Hosts — each
  with its own search and button, as the iPad's first tab does.

**The app is shown as SpectaShell** (Kennt, 2026-10-23), a name of the Specta family; the rest
of the decision, and what keeps the name sdTerm, is in AGENTS.md. *Turned down:* renaming the bundle
id and the iCloud container too, which before a release costs nothing in the stores but starts every
device's synced hosts, snippets and trusted keys anew, and its device key, which every host would
have to be told again.

**The app's icon is the designer's** (2026-10-23): a pair of round glasses whose lenses hold a
prompt and a cursor, on violet. Its three pictures (default, dark, tinted) are kept as delivered in
`client/Icon/`, and `scripts/make-app-icons.swift` makes both icon sets from them: the iPad and
iPhone's single 1024-pixel icon with its dark and tinted appearances, opaque and without an alpha
channel (the App Store refuses one); and the Mac's at every size on macOS's grid — the picture as
the rounded body, 824 of 1024 pixels with continuous corners and a shadow, since macOS draws an
icon as it is and a full square would stand out among the Dock's. The designer's welcome pictures
are not used: they are a screen flattened into an image, with its text, which the first-launch
screen (ROUND3.md §12) will draw itself.

*Phase 3 built 2026-10-23*: History, triggers, Settings and port forwarding — the app's
`HistoryView.swift`, sdTermKit's `Triggers` (`TriggerBook.swift`) with `TriggersModel.swift`, the
new `SettingsView.swift` and the Mac's `MacSettings.swift`, `ForwardsModel.swift` and
`PortForwardingView.swift`, and the core's `forwards.go`, CheckPattern and TerminalTriggers.
Settled while building it:

- **The file manager stays M7** (§5.6): the design's SFTP view is that file manager's, not a
  phase of round 3.
- **Triggers are records like snippets, with sdterm's four built in** (CUDA out of memory, a Python
  traceback, Killed, Segmentation fault) under fixed ids and dated 1970, so every device makes the
  same ones and any change on any device wins; a default is turned off, never removed, since a new
  device would make it again. *Turned down:* defaults kept outside the book with only a switch each,
  which could not be edited.
- **A pattern is checked by the core before it is kept** (CheckPattern): the terminals match with
  Go's regexp (RE2), and a pattern it cannot read fails every terminal it is given to; the app's own
  regular expressions read a different language. Triggers changed while terminals run reach them
  at once (TerminalTriggers), and a terminal on a host keeps them when it connects again.
- **The Mac's Settings is AppKit's tab view in its toolbar style** — Text, Colours, Keyboard, Shell,
  Triggers, iCloud — each tab one part of the same SwiftUI form the iPad shows whole in its sheet.
  The colour schemes keep the terminal's names, drawn as round 3's swatches.
- **History's Run Again runs the command in the pane in use**, as a snippet is run, and brings that
  pane forward; it is off while no pane is open. Clear History is on the History page.
- **A host of the book is the same host by any name that goes to it** (2026-10-25, found in a
  review of History: "CalidaLab" and "calidalab" were two chips). `ssh calidalab`, an alias of
  `~/.ssh/config` whose HostName and User are the book's CalidaLab's, is that host
  (`ConnectModel.savedHost`): its commands, tab, system and keys go with it. History groups by the
  saved host's id, under its name now, and matches a command recorded by its place before to the
  host that place goes to; Failed, another kind of filter, stands apart after the hosts.
- **…and by any address of the same machine, known by its machine id** (Kennt, 2026-10-25: the
  iPad showed the CalidaLab droplet's shell as "100.64.0.10", its Tailscale address, and the Mac
  as "CalidaLab"). Connecting reads the host's machine id — `/etc/machine-id`, D-Bus's, or a Mac's
  `IOPlatformUUID` — with its system, and the app is given a digest of it, never the id
  (`Opened.host_machine`). A saved host keeps the machine it was seen to be (`SavedHost.machine`,
  synced), another address the machine it was seen to be on this device (`HostBook.seen`); an
  address seen to be a saved host's machine, with its user, is that host: its tab, Running card,
  tile and History go with it. Two saved hosts of one machine leave it to neither. *Turned down:*
  the host key, which the user proposed first — one machine holds several (ECDSA, Ed25519, RSA) and
  shows the one the connecting side trusts: the Mac trusted the droplet's Ed25519 key in
  `~/.ssh/known_hosts` for its public address and its ECDSA key in sdTerm's for the Tailscale one,
  and the iPad had trusted none for the public address. *Cost:* an address is known as its host
  only once each has been connected to after this build, on some device for the saved host.
- **A shell kept on a host is named after the saved host it was opened from, on every device**
  (2026-10-27, played on the Mac, the M5 iPad and a teammate's iPad: the GPU box saved twice, by
  its LAN address and its Tailscale one, both in a team's group, and the Mac's "GPU Box TEST team"
  shell was "GPU Box LAN" on the teammate's iPad). Each device lists a machine's keepers by each of
  its addresses and named a shell after whichever listing it showed first, by address order, so
  the name followed which addresses that device reached. The app now gives a new keeper its saved
  host's id (`TerminalOpen.origin`), which the keeper keeps as given whoever attaches later
  (KEEPER.md §3, `origin`) and hands back in its listing and on attaching
  (`KeptTerminal.origin`, `Opened.keeper_origin`); the pane, its tab, its Running card and its
  History are named after that host when the device's book has it (its own, or a team's group,
  whose hosts keep their ids), and a saved layout keeps it. Running shows the shell under that
  host's listing when it reached it, so Watch goes through it; else under the address that did,
  still named after its origin, and a host's card counts and continues the shells named after it.
  A keeper started before, or from a host not in the book, is named by its address as before.
- **A host saved with no user gets the user its first login was as** (Kennt, 2026-10-25: the iPad
  named MacbookPro's two shells, opened on the Mac as `kennt@100.64.0.30`, by their address).
  No user is each device's own — the core logs in as `$USER`, the Mac's login name, an iPad's
  "mobile", which is no one's on a host — so a host saved on the Mac with none was another login on
  the iPad, and one that would fail there. The core says who a connection logged in as
  (`Opened.login_user`); the first login to such a host writes that user in (`noteLogin`), which
  syncs, and its keep-shells and agent-pages choices follow it to its new key. Until then no user,
  on either side, is read as this device's own: `100.64.0.30` and `kennt@100.64.0.30` are one
  login on the Mac. *Turned down:* reading no user as this device's own and writing nothing, which
  names the shells on the Mac but leaves the iPad logging in as "mobile".

### 6.1 Windows, tabs and panes

The model is sdterm's: a window holds tabs, a tab holds panes split side by side or stacked, each
pane a terminal. Its rules come with it from `layout.go`: a new tab or split starts in the folder of
the pane in use (OSC 7); a split goes next to that pane, inside its split when the axis matches;
when a pane closes, the one before it takes the keyboard; a shell that exits with 0 closes its
pane, any other end keeps it with a line saying why; the layout is saved at every change, not at
quit. The model is the app's, in Swift, since the platform's windows and tabs hold it; the code of
`layout.go` is the reference, not copied.

**A window holds desks, a desk panes, a pane tabs** (Kennt, 2026-10-29, after a brainstorm: tabs in
each pane, as cmux has them, and the window's tabs as CDE's desks). What the window's strip holds
is a desk — "New Desk", "Close Desk", "Rename Desk…" — a place to work on one thing; its panes are
split as before, and each pane may hold several tabs, shells and pages, one shown, the others kept
with their handles, alive. Every pane has a thin bar of its tabs (`PaneTabs.swift`), with one tab
too: the first build drew it from two tabs on, and Kennt did not see it was there ("each split gets
its tabs, as in cmux"). Each tab is named by what it shows — a shell by the program in front or, at
its prompt, its folder; a page by its title — with the amber dot of one that waits, and Rename Tab…
and Close Tab in its menu. The bar's right end has the pane's own buttons, New Tab, the globe (a
port of its shell, or the web, as a tab of the pane) and the two splits; each first makes its pane
the one in use. Until then the splits and the globe were the desk strip's, about whichever pane was
in use, which a desk of several panes left the user to guess. The tree keeps the tab shown
of each pane as its leaf, and the desk the rest (`TabModel.stacks`), so splitting, resizing and
Equalize Splits are untouched; a pane of tabs is saved with its tabs and the one shown
(`SavedPane.tabs`, `selected`, `tabName`), and a layout from before reads a tab a pane.
- *Keys:* New Tab (Command-T) adds a shell as a tab of the pane in use, New Desk (Shift-Command-T)
  a desk; Close Tab (Command-W) closes the tab in use, its pane with its last, Close Desk
  (Option-Command-W) the desk; Select Next and Previous Desk keep Shift-Command-] and [, and
  Command-1 to 9 show a desk by number; Select Next and Previous Tab are Control-Tab and
  Control-Shift-Tab, round the pane in use's tabs.
- *Pages as tabs on the iPad and iPhone:* a page opened from a shell is a tab of the shell's pane
  there, so the shell and its page each take the whole width in turn — what the iPad lacked for
  working on a web service (Kennt, 2026-10-27); the Mac, wide enough, keeps it in a pane beside.
- *A desk is named after its first shell,* "host · folder" (`GPU Box · sdTerm`, the host's home not
  said; a local shell by its folder), so its name stays as the pane in use moves; until then it was
  the pane in use's host, or a local program's title.
- *Turned down:* the desks as a list in the sidebar, cmux's workspaces: the sidebar holds the app's
  pages, and an iPad held upright hides it, so moving between desks would take opening it each
  time. Windows and desks do not sync between devices (§6.7), so the deeper layout is this device's
  file only.

- **The Mac's tabs are the iPad's: one strip of the app's own, in the title bar's row** (Kennt,
  2026-10-25: "the Mac design is cluttered — tidy it into traditional tabs", beside Termius's one
  row and the iPad's strip). A window holds its tabs as the iPad's does (`WindowModel`, shared): the
  sidebar's page first, then a pill per terminal tab with its host's tile, title and marks, then
  "+", and at the right, while a terminal tab is in front, Split Left and Right, Split Top and
  Bottom and the ⋯ menu of the pane in use (`PaneMenu`: Rename Tab, Send File to Host, Open Folder
  in SFTP, Find, Close Pane), then the bell of the notices (§6.5) and the side panel's toggle
  (`WindowTabStrip`, sized by `TabStripMetrics`: 52 points high on both, the Mac's pills 32 points,
  the iPad's 36). The splits are one click each, as cmux has them, and not in the ⋯ menu, so each
  is once; the Mac had no ⋯ menu until Kennt asked for the iPad's (2026-10-25). The tab in front
  shows its close button, the others theirs under the pointer; the strip's empty space moves the
  window, and its first click in a window behind acts as well as bringing it forward. The sidebar's
  toggle is in its header, beside the traffic lights, and first in the strip while the sidebar is
  closed; the sidebar's edge is drawn, a line of the cards' border colour, since a terminal's colour
  scheme may be near the sidebar's (Kennt, 2026-10-25: "the two cannot be told apart").
  Command-T opens a tab, Command-W closes the pane in use (on the page with no tab, the window),
  Option-Command-W the tab, Shift-Command-W the window, which asks first when it holds a shell;
  Shift-Command-] and [ go round the strip, the page counting as its first, on the iPad too.
  Each window is one `NSWindow` (`MacChrome.tabbedWindow`, `MacWindowController`) with a
  transparent title bar whose title is not drawn but still set, for the Window menu and Mission
  Control, and an empty unified toolbar: it makes the title bar 52 points high with the traffic
  lights in its middle, the strip's row (Kennt, 2026-10-25: at the traffic lights' own 32 points
  the tabs sat too close to the top), and with nothing in it the clicks there reach the strip
  (`WindowTabsTests`, and a real click on the strip's sidebar toggle). Evidence, from prototypes on
  macOS 27: the system's tab bar cannot be hidden while a window has two tabs, so it could not give
  way to a strip; a toolbar item sits on glass and does not fill the row, and the title stayed;
  moving the traffic lights by hand into a taller row was undone by AppKit at every resize, which
  lays the title bar out at its own height again. The first prototypes found a strip under a
  toolbar getting no clicks; that was the scroll edge below, not the toolbar: the sidebar's and
  content's SwiftUI take no safe area from the title bar (`safeAreaRegions = []`,
  `MacChrome.split`'s `underTitlebar`), since with it a page's scroll view reached up under the
  strip and its scroll edge backdrop covered the strip and the sidebar's header (found in the
  window's view tree). *Given up* with the system's tabs: Merge All Windows and dragging a tab out
  into a window of its own. *Turned down on 2026-10-23, then taken:* a strip of sdTerm's own "would
  have to rebuild all of that, as iTerm2's does" — what it rebuilt is the tab model the iPad already
  had. Windows are AppKit's (`NSWindow`), which give sdTerm the first responder and restoration
  directly. *Why AppKit and not SwiftUI's `WindowGroup`:* SiliconDesk hit SwiftUI saving window
  frames under a per-build key, and a terminal needs exact control of which view holds the keyboard
  (sdterm.md §2.4).
- **The iPad's windows are scenes**, and since iPadOS has no window tabs, a window shows its own
  tab strip, the same as the Mac's.
- **An iPad window closed for good leaves its shells to their keepers** (Kennt, 2026-10-26).
  Closing a window means removing its scene in the app switcher, or Close Window. Its shells are
  detached, as when the app quits, so another device or a later window can take them; a shell with
  no keeper ends, as nothing can keep it. The window is forgotten, here and in the saved layout.
  The system names the closed scene session, not the window, and may do so only at the next
  launch, so each window saves the scene it lives in. Before this, a closed scene's window stayed
  in memory with its connections until the app quit, and in the saved layout for good.
- **Panes** are laid out by one SwiftUI split view on both platforms, the terminal views inside it
  as representables, as in SiliconDesk; dividers drag. Each split keeps its children's shares of its
  length, saved with the layout, so a divider dragged stays where it was put across launches —
  SiliconDesk gave every child an equal share (`client/sdTermKit/Sources/Layout`). A divider's
  handle lies over the panes, centred on its line — 10 points wide on the Mac, 22 for a finger — and
  its resize pointer is set again as the pointer moves over it (Kennt, 2026-10-27: the pointer came
  and went): laid in the line's place, the pane after it covered half of it, and the terminal
  beneath, which sets the arrow as the pointer leaves it, now and then took the pointer from one
  pushed on entering.
- **Equalize Splits gives every split of the tab in front equal shares, level by level; a divider
  double-clicked evens the two panes beside it** (a review of 2026-10-27; `PaneTree.equalized`,
  `SplitShares.evened`). Shell ▸ Equalize Splits, Control-Command-= (Ghostty's key for it), on the
  Mac and in the iPad's Shell menu, and in the ⋯ menu of both. Level by level, as each split is a
  layout of its own: a pane beside a split of two keeps half, the two share the other half — not a
  third each, which would make every pane equal by moving dividers the user did not ask about. Both
  go through the tab's tree as a drag does: each pane is drawn at its new size, which goes to its
  program (the keeper's terminal is resized, the program signalled; a full-screen one redraws at the
  new size, `TestAShellInAKeeperIsToldItsNewSize`, `TestAFullScreenProgramRedrawsAtItsNewSize`), and
  the shares are saved with the layout and restored at the next launch. They stay on the device, as
  windows and tabs do (§6.7): another device lays its own window out at its own size. On the Mac a
  divider's double-click is its drag's own click, counted by AppKit at the user's double-click speed
  (`NSEvent.clickCount`), so the two never compete for a click; on the iPad a double tap. Checked on
  the Mac that day, five local shells with `top` in one: Equalize Splits from the Shell menu and the
  ⋯ menu evened them, `top` redrew at its new width, a divider double-clicked evened its two panes
  only, and the layout came back as it was after a relaunch.
- **The iPhone shows one pane at a time.** A tab with splits shows the pane in use, with a control
  to move to the others; tabs are chosen from a switcher. A split made on the iPad and opened on
  the iPhone keeps its panes.
- **The iPhone's window is the iPad's window shown another way** (built 2026-10-23, M5;
  `PhoneWindow.swift`): a tab bar of Hosts, Snippets and Settings, whose Connections section holds
  Keys, Known Hosts, Port Forwarding and History (design ROUND3.md §9); the terminal drawn over it,
  one pane at a time, with a strip of pane chips and a sideways swipe between them; the tab
  switcher of ROUND3.md §11. Its tabs, panes and dialogs are `WindowModel`'s and `WindowView`'s,
  so nothing about a shell differs between the two layouts, and a page is opened with
  `WindowModel.showPage`, which sets the iPad's sidebar page and the iPhone's tab together. The
  terminal is drawn over the tabs rather than presented: a dialog `WindowView` presents (a password,
  a host key) then still comes up over it.
- **The iPhone's layout is also an iPad window's of compact width** (beside another app, or in
  Slide Over), as the system's own apps do; an iPhone keeps it in landscape, where the largest are of
  regular width. The library pages take their compact form there: an inset list under the
  navigation bar's large title, search and actions, with the design's swipe actions.
- **Keyboard focus** is the platform's: each pane is a real view in a real window, so the
  `KeyboardRelay` SiliconDesk needed for its shared window is not taken; a pane that becomes the
  one in use is made first responder.
- **A pane under something drawn over it holds no keyboard** (`TerminalPaneView.covered`,
  `PagePane.covered`; Kennt on the iPhone, 2026-10-26). The iPhone's tab switcher is drawn over
  the terminal, which kept the keyboard, and the on-screen keyboard with its key row covered the
  switcher's lower half and New Tab. Covered, a terminal gives up the keyboard and refuses it
  however it comes — a tap, a focus request, or UIKit giving it back after a sheet. Uncovered, it
  takes it back only if it held it, with the on-screen keyboard shown or put away (⌨) as before. A
  page gives up its field's keyboard; the user taps the field again, as in a browser. *Why not a
  resign sent down the responder chain:* the app sent one, and it never reached the terminal. The
  view declines every action it has no menu item for (`canPerformAction`), so UIKit passed the
  resign on to a view above it.
- **A tab's menu closes it, the others, or the tabs whose shells have all ended** (Close Tab,
  Close Other Tabs, Close Ended Tabs; `TabCloseMenu`). The menu is a pill's on the iPad and the
  Mac, and a tab held in the iPhone's switcher (Kennt, 2026-10-26: a swipe is not found by
  looking, and one would hold a tab and expect a menu). An ended shell is one found gone (closed
  elsewhere, expired, gone with a host's restart) or whose program exited. Such tabs pile up on a
  device that was away while another device closed the shells, and nothing brings them back.
  Shells taken over by another device or with a dropped connection are not ended.
- **A tab can be named** (Rename Tab…, Shift-Command-R; on the iPad also the tab's and the title's
  menus), as cmux names its tabs (Kennt, 2026-10-23). A tab is named after its pane in use — a pane
  on a host by the host's name, a local shell by the title its program set, else its folder — until
  the user names it; the name then stays whatever runs in it, until it is cleared. **What a program
  on a host calls itself is said beside the name, not as it** (Kennt, 2026-10-24): bash's
  "kennt@kennt-Ubuntu: ~" cut to fit the iPhone's header said little and named no host, so the
  header reads "GPU Box" over "kennt@kennt-Ubuntu: ~", and Claude Code's tab "GPU Box" over "Claude
  Code · ~". **Tabs that share a host say what runs in each** ("GPU Box · claude"), and where that
  is the same too, their folder ("GPU Box · bash · app"), and where even that is, their number from
  the second on ("MacBook pro · zsh · ~ 2") (Kennt, 2026-10-24: three "MacBook pro" tabs could not
  be told apart): among a window's tabs on the iPad, among all the app's on the Mac, where a tab can
  be dragged to any window (`TabModel.titles`). This device's own tabs alike are told apart the same
  way since 2026-10-27, when two shells in the home folder were both "kennt"; a word the title says
  already is not said again. It is the tab's, saved with the layout (`SavedTab.name`), and stays on
  the device: a shell taken over on another device is named there by what runs in it. The Mac's
  system tabs offer no rename of their own, so it is a menu command.
#### 6.1.1 Pages beside a shell

**A page a shell serves opens in a pane beside it** (Kennt, 2026-10-25, after cmux's browser pane):
what a shell on a GPU box starts — ComfyUI on 8188, JupyterLab, a dev server, TensorBoard — is
seen next to the shell that started it, in the same tab, instead of in another app. On the iPad
Safari inside the app (§5.7) covered the whole window, so the shell and its page could not be seen
together, and a link a shell on a host printed (`http://localhost:8188`) opened this device's own
localhost, where nothing listens.

**The pane is a browser** (Kennt, 2026-10-27): a page goes wherever its links, its redirects and the
address typed in its bar take it, and a page of the web at large can be opened beside a shell.
*Why:* developing a service from a shell on the iPad meant the page, the code and the shell side by
side, and the page left for Safari at its first link to another address — a login at Google or
GitHub that comes back to the dev server, the server deployed, its documents — so the iPad went back
and forth between apps, and a login that comes back to `localhost` broke. The Mac's browser is a
window beside; the iPad's is another app. *Turned down:* keeping the pane to its host's port, as
decided on 2026-10-25, for the reason above.

- **A page pane is a leaf of the tab's tree beside its terminals** (`PaneID.page`): it splits,
  resizes, takes the keyboard and is saved with the layout as a terminal is. It is the shell's
  companion, not a browser: a tab closes with its last shell, its pages with it, and a tab is named
  after its terminal last in use, so a page in use leaves the tab named after the shell beside it.
- **What opens one:** an `http` link to `localhost`, `127.0.0.1`, `0.0.0.0` or `[::1]`, in a pane's
  output (`LocalPage`); Open Page Beside in the menu of a port in the status line; the tab strip's
  globe, whose menu lists the ports the shell in use listens on and Web Page, a blank page of the
  web with its address field ready; and Open Location (Command-L): the address field of the page in
  use, else a page of the web beside the pane in use. A page of a host opens over a forward of its
  port (§5.7); a page of this Mac at the address printed. A link of the web a shell prints opens
  beside it where Settings ▸ Shell ▸ Open Web Links Beside the Shell says so — on by default on the
  iPad and iPhone, off on the Mac — else in the system's browser.
- **A page holds its forward.** It uses the forward of its host's port when one runs, else starts
  one; a forward a page started stops when the last page holding it closes, and one started
  otherwise (the Port Forwarding page, a saved forward) runs on. On the iPad and iPhone the forward
  stops with the app away and starts again when it comes back (§5.7); a page whose port here
  changed then loads again at the new one, at the path it showed.
- **Each host's pages keep their own website data** (cookies, storage), in a store named after the
  host (`WKWebsiteDataStore(forIdentifier:)`): every forwarded page is `127.0.0.1:<port>` here, so
  one store would hand a login to GPU box A's 8888 to whatever host's 8888 is forwarded there next.
  Pages of the web keep theirs in a store of the web's own, apart from every host's; a port page
  that goes to another site keeps that site's data with its host's, so a login that comes back to
  the server finds what it left.
- **Where a navigation goes** (`WebPage.route`): an address of the web stays in the pane, and a
  window the page opens (`target="_blank"`) opens in the same pane. A loopback address means the
  host of the shell the page is beside, as a link that shell prints does: a port page's own port
  goes to its path over its forward — a login sends the browser back to
  `http://localhost:3000/callback`, which on the iPad is the forward's port here — and another port
  of the host opens in the page's place, over a forward of its own. An address of another scheme
  (`mailto:`) goes to the system. Its alerts, confirmations and prompts are asked as the platform
  asks them; a file to upload is picked with the platform's picker; a download is saved where a file
  dropped on a pane goes (the Mac's Downloads, the app's Documents on the iPad and iPhone,
  `DeviceFiles.downloads`), said in the pane's bar.
- **The pane's bar** holds Back, Forward, Reload, the address field, Open in Browser and Close. The
  field shows a port page's host before the address as its shell prints it
  (`http://localhost:8188/lab`), not the forward's address here, and takes an address or words to
  search for (`WebPage.typedURL`): one with a scheme as typed, a loopback one or a name with http or
  https put before it, else a Google search. The page's title is its tooltip.
- **It is WKWebView.** §5.7 kept Safari inside the app for Open in Browser because a web view of
  the app's own would have to build downloads and uploads again; Safari inside the app cannot be
  laid out in a pane (it is presented over the window), so the pane builds them, and the Port
  Forwarding page keeps Safari.
- **The iPhone shows a page as it shows a pane**: one at a time, with a chip in the pane strip;
  the sideways swipe stays the terminal's, as a page scrolls sideways itself.
- *Not done:* tabs, bookmarks, a history to search, passwords, or clearing a store's data from
  Settings.

#### 6.1.2 Pages an agent uses

**A coding agent in a kept shell uses the pages beside it** (Kennt, 2026-10-25): Claude Code or
Codex on a GPU box opens the dev server it started in a page beside its shell, reads it, clicks,
types and looks, and fixes what it sees, while the user watches the same page. *Evidence:* cmux
offers this (`cmux browser`: snapshot, click, fill, eval, screenshot, and an MCP server) to agents
on the same Mac, with a relay for its `cmux ssh` workspaces whose docs name notifications but not
the browser; Wave's `wsh web open` opens a page from a host but cannot drive it; Termius has no page
at all. No terminal found lets an agent on a host, or on an iPad's host, drive the page the user
sees.

- **Agents use the pages of their host's ports only, and only while a page is at its port**
  (2026-10-27, the pane a browser). A page of the web is not among a tab's pages to an agent, and a
  port page gone to another site — a login, a link — refuses an agent's commands until it is back
  (`WebPage.isOnItsPort`). The web at large says what it likes to an agent that reads it: a far
  wider door for instructions not the user's than a server of the user's own
  (`PageAgentsTests.aPageOfTheWebIsNotAnAgents`).
- **The agent's command is the keeper program**, which is on every host whose shells are kept (§5.3)
  and in the Mac app: `spectashell-keeper page <command>` for any agent that runs commands, and
  `spectashell-keeper mcp`, an MCP server on standard input and output, for agents that take tools
  (`claude mcp add --scope user spectashell -- ~/.local/share/spectashell/current/spectashell-keeper mcp`,
  as Settings gives it, for every project of the user's). Its verbs are Playwright's and cmux's —
  open, snapshot, click, fill, type, press, select, check, wait, get, eval, screenshot, console —
  which agents already know. A host whose shells are not kept has no keeper program and no pages for
  agents: putting a program there was not what the user answered.
- **It finds its own shell.** The command looks for the keeper it runs under: `SDTERM_KEEPER_ID`,
  which keepers started from 2026-10-25 set, then its parent processes, one of which is a keeper's
  shell or the keeper itself (keepers started before set nothing). The keeper's description says
  which device holds the shell now (`meta.client_id`, `attached`); a shell no device holds has no
  page to use, and the command says so.
- **It reaches that device through a private socket on the host and the device's own SSH
  connection.** No port is opened, here or there. On a host, the core runs
  `spectashell-keeper pages-relay <device>` over an exec channel of each connection, for as long as
  the connection lasts; the relay listens at `pages/<device>.sock` in the keepers' folder, as
  private as it (0700, checked as it is, §5.3), and passes each request and its reply through the
  channel. On the Mac the core listens at that path itself, for the Mac's own shells. *Turned down:*
  OpenSSH's forwarding of a Unix socket (`ssh -R` with a path): it leaves the socket behind when a
  connection drops and will not bind over it (`StreamLocalBindUnlink` is off by default), so the
  next connection's would fail, and some servers turn it off; a loopback TCP port, as cmux's relay
  uses, which any user of the host can reach and so needs a secret of its own.
- **A host drives only its own shells' pages.** The core takes a request only for a keeper of a
  terminal attached over a connection to that machine (the same connection, or one to the same
  machine id, §6), and the app runs it only in the tab of that terminal. A page the agent opens is
  a page beside its shell like any other (§6.1.1): a port of its host's loopback, over a forward,
  with the host's own website data; any other address is refused. What the agent can do there is
  what the user of that host can already do — reach those ports — plus read what the page shows.
- **The page is the one the user sees.** Commands go to the tab's page of the port named, else the
  page the agent last used there, else the tab's only page. Every element the agent acts on is
  outlined for a moment, and the page's bar says the agent is using it. A host's agents can be kept
  off its pages from the host's menu (Let Agents Use Pages, on by default; per host, as Keep Shells
  is). That choice is the device's, kept in its settings and not synced: the page and its website
  data are the device's too.
- **What a page says is untrusted input to the agent** (2026-10-27, a review of the design). The
  agent reads the page's text — its snapshot, its console, what `eval` returns — and a page, or
  anything that put text in it (a comment, a log line, a file it lists), can tell the agent what to
  do: prompt injection. The agent's commands reach only its own host's pages, as the user of that
  host could already, so what a page can make it do on this device is limited to two things the
  app now holds back.
- **A page an agent used asks before it saves a download** (2026-10-27, `WebPage.agentUsed`). For
  as long as it is open — not only while the agent is named in its bar, since a command can set a
  download off later — every download from it asks "Save … ?" over the page; declined, nothing is
  written and its bar says so. A page no agent used saves as before (§6.1.1). *Turned down:*
  WebKit's `WKDownload.isUserInitiated`, whose answer for a script's synthetic click or a page's own
  script could not be verified.
- **The user stops agents on a page from its bar** (2026-10-27, `WebPage.agentsStopped`). While an
  agent uses the page, its bar says so with Stop; stopped, the bar says "Agents stopped" with
  Allow, and every command to that page is refused with words the agent passes on ("the user
  stopped agents on … in SpectaShell"). It holds for the page while it is open; Let Agents Use
  Pages keeps a host's agents off every page.
- **Settings ▸ Agents** gives the commands to copy that add the pages to Claude Code and Codex, on
  a host and on the Mac, and the page command for any other agent.
- **Snapshots name elements by ref.** `snapshot` gives the page as an indented tree of roles and
  names, as Playwright's accessibility snapshot does, with a ref (`e12`) on every element that can
  be acted on; a ref stays the element's until the page navigates. Actions take a ref, a CSS
  selector or a visible name. It is JavaScript in a content world of its own
  (`PageAgent.js`), so the page's scripts can neither see nor change it; `eval` runs in the page's.
  Events made by script are not the user's (`isTrusted` is false), which frameworks accept; typing
  goes through `insertText`, so a controlled input of React sees it.
- **The page's console is kept** — its last 500 lines and errors — from a script put in the page
  at its start (`PageConsole.js`), so an agent reads what the page logged and what threw.
- **On the iPad and iPhone**, as a page's forward, it works while the app is on screen (§5.7).

### 6.2 Menus and keys

The Mac's menu bar holds every shortcut (`MainMenu.swift`); the iPad's commands are the same items
with the same keys (`sdTermApp.swift`, shown when Command is held on a hardware keyboard), less the
Mac's windows. The complete list, menu by menu, is the user help's Keyboard shortcuts
(`Docs/help/shortcuts.md`), which a test keeps equal to the menu bar (§6.10).

- **SpectaShell** — Settings… (Command-,), Quit.
- **Shell** — New Window (Mac), New Tab (Command-T), New Connection… (Shift-Command-K), Split
  Left and Right (Command-D), Split Top and Bottom (Shift-Command-D), Equalize Splits
  (Control-Command-=), Open Location… (Command-L), Rename Tab… (Shift-Command-R), Close Pane
  (Command-W), Close Tab (Option-Command-W), Close Window (Shift-Command-W, Mac).
- **Edit** — the platform's Undo, Redo, Cut, Copy, Paste and Select All; then the terminal's own
  commands (TerminalKit's `TerminalAction`): Paste from History… (Shift-Command-H), Find…, Find
  Next and Previous (Command-G, Shift-Command-G), Previous and Next Prompt (Shift-Command-Up and
  Down), Select Output (Shift-Command-A), Copy Output.
- **Snippets** — the first nine snippets of the host in use (Control-Option-1 … 9), Edit Snippets….
- **View** — Bigger and Smaller Text, Actual Size, Show Status Line, Show Side Panel
  (Option-Command-I), Go to Next Waiting (Shift-Command-U).
- **Window** — Select Previous and Next Tab (Shift-Command-[ and ]), and the platform's own.
- **Help** — SpectaShell Help (Command-?, §6.10).

**The terminal's commands go through the responder chain, on the iPad too** (2026-10-28). A menu
item, or the iPad's command, sends the action's selector to the first responder, and the terminal
view that holds the keyboard answers and validates it; a view that took the keys itself would answer
before the menu. *Evidence:* until then the iPad had none of the Edit and View commands, and Paste
from History could not be reached there at all (found while writing the user help).

*Changed from the first plan:* no Connect to ▸ submenu — the host book is the Hosts page, reached by
New Connection…, and on the iPad's key row by its Hosts key; no Ports item — a pane's ports are on
its status line and in the side panel.

### 6.3 Settings

The platform's Settings window (Mac) and screen (iPad, iPhone), from the logic of sdterm's Terminal
Options (`StyleManager.swift`'s Terminal section): font (SF Mono, D2Coding — the default on a device
with Korean among its languages — installed fonts on the Mac, fonts added from Files on the iPad
and iPhone), text size, colour scheme (Automatic follows the system's light and dark; CDE stays as
a scheme), Option as Meta, the bell, the scroll bar, the key row, shell integration, notify when a
command ends, triggers, snippets, and Agents: the commands that add the pages beside a shell to
Claude Code or Codex, to copy (§6.1.2). Snippets and triggers keep sdterm's fields (name, text, enter,
hosts; pattern, highlight, notify) and are edited in the app, since an iPhone has no text file to
open.

**The app has an appearance of its own: Automatic, Light or Dark** (Kennt, 2026-10-24), at the top of
Colours, on each device. The colour schemes colour the terminal only, so a user looking for dark
mode chose Basic Dark and got a dark terminal in a light app. The windows and their sheets take the
choice (`preferredColorScheme` on iOS, `NSApp.appearance` on the Mac), and the terminal's Automatic
scheme follows it; the colours a program is told when it asks (OSC 10, 11) follow it too, on the
iPad and iPhone as on the Mac. On the iPad, Settings opens from a gear in the sidebar's header as
well as from the device row, which did not look like a button.

### 6.4 The iPad and iPhone

- **The key row** is sdterm's (`TerminalKeyRow.swift`): Escape, Tab, Control, arrows and the rest,
  configurable, hidden while a hardware keyboard is attached unless asked. On the iPhone it
  scrolls sideways, since eleven keys do not fit across a phone held upright. **Its keys are the
  design's, in its order, and look as it draws them** (README §4; built 2026-10-24): ⌨ esc tab
  ctrl ↑ ↓ ← → { } | ~ / -, in `krBg` with `krKey` keys, ⌨ and { } in tint. The look is the app's,
  handed to the engine as a `TerminalKeyRowStyle` in the SwiftUI environment, so the engine holds
  no colour of sdTerm's. **⌨ puts the on-screen keyboard away and leaves the row docked at the
  bottom**: the view's input becomes an empty view, so it keeps the keyboard's focus — a hardware
  keyboard still types — and ⌨ again, or a tap on the terminal, brings the keyboard back.
- **Find** uses the system's find interface (`UIFindInteraction`) on the iPhone, where sdterm's bar
  is too wide.
- **Text size** starts at 14 points on the iPad, as in sdterm, and at 12 on the iPhone, so a
  phone held upright still shows a usable width (design ROUND3.md §9;
  `TerminalPreferences.phoneFontSize`, picked by the app, since the device's idiom is the main
  actor's to read).
- **The key row's { } opens a sheet of snippets on the iPhone** (ROUND3.md §3.3), not the iPad's
  menu: a menu shows a snippet's name but not its text, and the iPhone has no side panel to show it
  in. The engine offers it as a hook (`TerminalHooks.openSnippets`), so it knows nothing of
  snippets.
- **Selection** is sdterm's long press and drag; handles are a later improvement.

### 6.5 Attention and notifications

sdterm's attention rules (`attention.go`) come as logic: a pane whose program waits for the user
(agent status `blocked`, a notification) gets a mark on its tab until it is looked at; Go to Next
Waiting jumps to it; a command that ran longer than the setting says "Finished — 2 h 13 min"; a
burst of notifications is one. A notification for a pane not in front, or while sdTerm is not the
front app, goes to the system's notification centre; on the iPad and iPhone only while the app
still runs (§5.4).

**A tab shows what its programs are doing, as cmux and sdterm show it** (Kennt, 2026-10-24: "cmux's
features are all missing"; `TabMarks.swift`, sdterm's `tabMarks`): an amber dot while a pane of it
waits, else its progress ("40%", OSC 7501's or OSC 9;4's), and a spinner while a program in it works
— Claude Code thinking, a run busy with no measure — beside the dot. The marks are on the strip's
tabs, the iPad's and the Mac's, and the iPhone's pane chips and switcher; a Mac window whose pane
waits says so in its title ("● GPU Box"), for the Window menu and Mission Control. The app's badge
is the count of panes waiting — the Dock's on the Mac, the icon's on the iPad and iPhone, and the
iPhone's Hosts tab. Until then the status reached the app and rang the pane, but a working agent and
a run's progress showed nowhere.

**A pane that needs the user marks its tab red, before amber, as Running does** (a review of
2026-10-29). A pane that could not connect, whose link ended for good (not taken over), whose host
has not been reached for a minute, or whose program a crash ended (`TerminalHandle.needsUser`) gives
its pane's tab and its desk a red mark with a shape of its own, and its ring and status dot are red.
*Why:* such a pane was said only through the unread notice of its end, in amber — the mark of a
program that waits — so a desk was amber for a pane that could not connect while Running, which
lists no failed pane, was green: the two said different things of one state.

**Notices are under a bell at the top right of every window** (Kennt, 2026-10-25: put them where
they are seen; `Notices.swift`). The bell is in the tab strip, left of the side panel's toggle, on
every page and tab, with the count of notices unread, amber while one wants the user now. A notice
is kept of what Attention would announce for a pane out of view — a program waiting (amber), a run
or long command finished, one failed, a trigger's match (its own kind, no longer told as a
program's notification) — and of a connection that ended for good or could not be made. A
connection that drops and comes back by itself is no notice: after the Mac sleeps every pane on a
host would have one. Notices of one pane and kind within the burst interval, still unread, are
one, updated; looking at the pane reads its notices; a notice opens its pane, found by its keeper
when the pane was reopened since. The last 100 are kept, while the app runs.

**A pane is in view only while its window shows it and the window is in front** (2026-10-27,
`WindowModel.shows`): its tab in front with the keyboard in it, no page (Hosts, Snippets, SFTP…)
over it, and the window active — on the Mac the key window of the active app, on the iPad and
iPhone a scene that is active. The Mac and the iPad share the window's part of the rule. Until
then the iPad's asked only which pane its window had in focus: a program's notification for a shell
left behind Hosts, or while the app was in the background, counted as seen, and was neither kept
under the bell nor posted (Docs/USERS.md §2.4, played on the M5 iPad).

### 6.6 Coming back

*Built in M1 (2026-10-23), on the Mac.* The layout is SiliconDesk's saved windows with each pane
named by its shell's keeper id, which a local shell keeps across launches; each window carries the
boot it was saved in and each pane its folder and its resume command (`SavedLayout.swift`). A
shell left in a keeper that no saved window names gets a window of its own, so none is left
without one.


At launch the app rebuilds its windows from the saved layout, and every pane reattaches to its
keeper at once, on this device and on hosts (Kennt, 2026-10-24): a tab in the background keeps its
marks and the Dock's and Home Screen's badge (§6.5), which a pane not attached cannot have. The
hosts' logins asking at the same moment take one Face ID (§5.2). A pane whose keeper is gone after
a restart of its machine is offered to be reopened (§5.1, §5.3). *Turned down:* attaching a host's
panes only when their tab is first shown, which this section said until then and the app never
did — it would ask for Face ID tab by tab, and leave the background tabs' marks empty.

### 6.7 Syncing through iCloud

**The host book, snippets, triggers and trusted host keys follow the user through iCloud** (Kennt,
2026-10-23): a host added on the Mac is on the iPhone, ready to open.

| Synced | Stays on the device |
|---|---|
| Hosts: name, address, port, user, jump, kind, colour, group, what each was seen to be (system, platform, operating system), whether a keeper may be put there | The device key, which cannot leave its Secure Enclave |
| Groups: name, colour, the host to go through | Passwords and passphrases: never stored anywhere |
| Snippets and triggers; saved port forwards; the file manager's favourite folders (§5.6) | The Mac's `~/.ssh/config` and `~/.ssh` keys: the Mac's files, read there, never uploaded |
| Cloud inventories (§6.8): provider, name, group, login user, regions, machines removed; their machines as hosts | Cloud credentials: in the Keychain, never in CloudKit; through iCloud Keychain to the other devices only with the cloud's On All Devices on, else this device's alone |
| Trusted host keys (public; once one device has checked a host, the others need not ask), with when and where each was trusted | Settings (fonts and sizes differ by device), windows and tabs |
| Each device's public keys, its login key and listing key; which devices are approved; the keys taken off the hosts | |
| | History (a command line can hold a token), refused keys, where the device key was put |

- **CloudKit's private database through `CKSyncEngine`**, one record per host, snippet, trigger and
  host key, so an edit on one device and another on a second device merge record by record. *Turned
  down:* iCloud key-value storage — simpler, but a whole value is replaced on conflict (two hosts
  added on two devices at once would lose one) and it holds 1 MB. `CKSyncEngine` has known traps,
  written down from SpectaBooks: no `Task {}` from its delegate callbacks, and a device closed
  mid-upload catches up only when told to fetch.
- **A changed host key is still refused on every device.** A synced key is trusted as if this
  device had trusted it, and a host presenting a different one is refused as before (§5.2); the
  user forgets the old key on purpose, and that forgetting syncs too.
- **Each device logs in with its own key.** A host learns a new device's key by one password login
  from that device (§5.2).
- **A lost or sold device is taken off every host from another: Keys, Your Other Devices, Remove
  from Every Host…** (Kennt, 2026-10-27, after two reviews that day). Each device publishes its
  public keys in a record of its own (`Device`, `device-` and a SHA-256 of the device's id), written
  by it alone: its login key, whose private half stays in its Secure Enclave, and its listing key
  (§5.3). The other devices list it on Keys with both keys' fingerprints and where it stands. Remove
  from Every Host… is asked first — the question says to erase the device in Find My and remove it
  from the Apple Account, which the app cannot do — then checked with Face ID, Touch ID or the
  device's password. Each of the device's keys becomes a `RevokedKey` record (`revoked-` and a
  SHA-256 of the key), so no device puts its listing key on a host from then on, and the device logs
  in to each host of the book one after another and takes off every authorized_keys line holding
  either key (the core's RemoveKeys, `sshc/removekeys.go`, which keeps this device's own two keys
  and reads the file back to check). Hosts go one at a time because each may ask for Face ID or a
  password, and a dozen questions at once would be answered unread. Each host's outcome stays on the
  sheet — taken off, not there, or why not — and Try Again goes to the hosts it could not be done
  on. A team's hosts are tried too: the lines there are the user's own devices', in an account the
  user logs in to. *Why every host:* where a device put its key stays on that device (the table
  above), so no other device knows where the lost one's key went; trying a host the key is not on
  costs one login, and the host says so. *Turned down:* syncing where each device put its key, which
  would tell every device which hosts each one reaches and still miss a key put on by hand.
  *Evidence:* until then no device could tell which line on a host was another's, and Keys showed
  this device alone (the review of 2026-10-27).
- **Every login takes the revoked keys off the host it logs in to, on every device** (a review of
  2026-10-27). The core is told the revoked keys (`SetRevokedKeys`) at launch and at each change,
  and at each login — with a key or a password — takes off every line holding one (`takeOffRevoked`,
  each set once per host in a run), and over the logins already open when the list changes. A host
  that was off or failed when the device was taken off, or added since, loses its keys at the next
  login of any of the user's devices. A team's host someone else shares is the one place the core
  changes a teammate's account by itself (§6.9): taking a key off lets no one in. A revoked key goes
  on no host, whoever's list still holds it, and while one of this device's own keys is revoked the
  core puts no key on any host, its own or another's. A line is found by its key alone, never by its
  comment (`TestARevokedKeyComesOffAHostAtALoginATeamsToo`, `TestARevokedListingKeyGoesOnNoHost`).
  *Turned down:* finding lines by their comment too (the review asked for it): every iPad is "iPad"
  to an app, and two of them once took each other's shells for their own (2026-10-25), so a line
  found by its comment may be another device's, and taking it off locks that device out.
- **A device taken off cannot give itself back: it makes new keys, and an approved device approves
  them** (Kennt, 2026-10-27). What is revoked is keys, not a device: a revoked key never goes on a
  host again, under whatever device id it comes back — the id lives in the app's defaults, and the
  app installed again keeps its Keychain keys but makes a new id. The device taken off says so on
  its Keys page, with who took it off and when; Make New Keys… (Face ID) writes over its old keys in
  the Keychain, which is the end of a Secure Enclave key, whose wrapped blob was the only way to it
  (`KeychainIdentityStore.replace`), tells the core the new ones (`SetDeviceKeys`), and the device
  waits for approval; each host learns the new device key at its next password login. *Evidence:*
  the first build had the device give itself back (Use This Device Again), so whoever held it
  unlocked, or its iCloud account, could undo the removal; and the removal was a field of the
  device's own record, which a rename on the device written after it put back to not taken off — the
  later record won. Approvals and revoked keys are records of their own now, never changed, only
  added.
- **A device's listing key goes on hosts only once an approved device approves it** (Kennt,
  2026-10-27). A new device waits; an approved device's Keys page shows it with Approve…, asked and
  checked with Face ID, which writes a `DeviceApproval` (`approval-` and a SHA-256 of the device and
  its listing key) for the listing key it publishes, so keys made anew wait again. Only an approved
  device approves another or takes one off the hosts. The first device of all — no device was ever
  approved, and iCloud was read whole in the run — approves itself and every device already in the
  book, whose listing keys went on hosts before approvals were kept, so nothing changes for them;
  two devices reading an empty zone at once both do, harmlessly. A waiting device with no approved
  device at hand — the one that could approve it was the one lost — may Start Over… (Face ID): every
  other device's keys are revoked, and it is approved. Someone signed in to the user's Apple Account
  gains nothing by it: the user's devices, revoked, put no key anywhere, so no one puts the
  stranger's key on a host, and each of them says on its Keys page that it was taken off and from
  which device. *Why:* until then a device signed in to the user's iCloud by anyone had its listing
  key put on every host by the user's own devices, and read the shells' names and last lines there.
  *The records hold what the app wrote:* records in sdTerm's container are written only by apps
  signed with its team's profile, and no CloudKit web services token is ever made for it, so a rule
  the app keeps is a rule of the records. *Cost:* a new device needs one approval from another,
  once.
- **The Mac, distributed directly, needs a Developer ID provisioning profile** for CloudKit, which
  Apple's capability table lists for Developer ID apps; the same profile lets the Mac use the
  data-protection keychain, which SiliconDesk's Mac app could not without one
  (`DeviceIdentity.swift`). To be confirmed with a signed build in M4.

*Built in M4 (2026-10-23)*: sdTermKit's `Sync` (`SyncedItem.swift`, `SyncLedger.swift`,
`CloudSync.swift`) and the app's `AppSync.swift`. Snippets became one more kind of record in phase
2 of the round-3 screens (`snippet-<uuid>`), and a trusted key's record grew `trusted` and `device`
(§6); triggers will be another. Verified the same day between the Mac and the iPad Pro (2nd
generation), development environment: the iPad's hosts, choices and trusted keys reached the Mac
at its launch by the read of the whole zone; a host added on the Mac appeared on the iPad, and its
deletion followed.

- **One zone, `sdTerm`, one record per thing, named the same on every device** — and a zone per
  group shared with a team, whose records are named the same (§6.9). A host is
  `host-<uuid>`; a choice of keeping shells on a host and a trusted key are `keep-` and `key-` and a
  SHA-256 of what they are about, since `[nas]:2222` or a key cannot be a record's name. A key's name
  is made from its host and key together, so a key trusted on two devices is one record, never
  changed, only added or deleted.
- **A ledger, not a list of changes.** The device keeps what iCloud last held (each record's item
  and system fields, `sync.plist`, 0600); whatever differs from it is sent. An edit made while sync
  was off, a key the core trusted, a send cut short by a crash: all are found by the same comparison,
  and nothing is sent twice.
- **A record an earlier build read is read again by a build that knows more of its fields**
  (2026-10-25). The ledger keeps, with each record, which fields it was read with
  (`SyncedItem.schema`, raised whenever a record gains a field), and the read of the whole zone
  takes a record again when its change tag is known but its fields were not. *Evidence:* the M5
  iPad, still on the build before clouds, took the Mac's change to CalidaLab without its cloud
  machine; the next build, reading the zone, saw the change tag it knew and left the record — so the
  field stayed out, and the next change made there would have cleared it on every device. A list
  field is also left out of a record when the list is empty: CloudKit refused to make the first
  cloud's `regions` from an empty list ("cannot use an empty list to initialize a new field").
- **A new record type or field reaches the production environment by hand.** Development builds make
  them as they are first saved; the App Store and TestFlight builds use the production schema, which
  only CloudKit Console's Deploy Schema Changes fills. Before a TestFlight build after 2026-10-25
  that means the `Device`, `DeviceApproval`, `RevokedKey` and `CloudInventory` record types and the
  Host record's `platform`, `os` and `cloud…` fields. `Device` was `ListingKey` in development
  builds until 2026-10-27, renamed when it gained the login key, before anything was deployed.
- **Only a kind of record named as taken out is deleted from iCloud; any other this build cannot
  read is left alone** (2026-10-27). A ledger an earlier build kept still holds the `ListingKey`
  records, and its items are read as one: a single kind this build did not know made the whole file
  unreadable, so the device lost its engine state, sent everything again, and the old records stayed
  in iCloud with no build left to delete them. The kinds taken out are named
  (`SyncedItem.retiredKinds`: `ListingKey`); one is deleted wherever it is found — an entry of the
  ledger, a record fetched or read with the zone — kept by its name until the server has none
  (`SyncLedger.retired`), and a team's record the server will not let this device delete is left
  there. Any other entry or record this build cannot read may be a later build's, on a device run on
  an earlier build again: the entry is dropped from the ledger and the record left in iCloud
  (`SyncTests.anEntryOfAKindThisBuildDoesNotKnowIsLeftInICloud`,
  `aRecordOfAKindThisBuildDoesNotKnowIsLeftAloneAndOneTakenOutIsDeleted`). *Evidence:* the first fix
  deleted every entry it could not read, which would have deleted a later build's records on every
  device (the review of 2026-10-27).
- **Of two devices' changes to one host, the later wins** (`modified`, set where the user made the
  change). A deletion here wins over a change there; a deletion there wins unless this device
  changed the host since it last synced. Two hosts added at once on two devices are both kept, in
  the order they were created (`created`).
- **The whole zone is read at launch, at Sync Now, and on coming forward after 5 minutes.**
  `CKSyncEngine.fetchChanges()` does nothing unless a push told the engine its database moved:
  SpectaKool's Mac, closed while its iPad sent, never fetched in four launches (2026-10-08, "no
  zone IDs needing to be fetched"). sdTerm's zone is a few dozen small records, so reading it and
  weighing each against the ledger is cheap, and a record saved or heard of while the read was under
  way is left out. Pushes are registered for (the Mac's delegate, iOS's `AppDelegate`) and fetched
  as they come.
- **A team about to be acted on is read whole first: its page opened, Who May Log In… for one of
  its hosts** (2026-10-27, `CloudSync.read`). A push can come minutes late: a teammate renamed a
  team's host, the M5 iPad had it at once, and the running Mac 4 min 12 s later — APNs held
  CloudKit's low-priority push for the Mac (apsd's log: the push's server time 11:23:17, received
  at 11:27:29), and the app fetched within a second of it. That morning a member's new key reached
  the running Mac only after a relaunch. The app cannot hurry a push, so where a team's latest
  state matters — letting a member's key in, seeing who a team is shared with — that team's zone is
  read from iCloud as the page opens, and what arrives shows in place. *Turned down:* reading every
  zone on a timer while the app runs, which spends the network and battery for changes no one is
  looking at.
- **The trusted keys stay the core's file.** The core sends its list after Ready, after the user
  trusts a key, and as the answer to the app's TrustHostKeys and ForgetHostKey, each answer naming
  its request. A key from another device counts as trusted from the moment the app sends it until
  the core's answer to that request: a list the core read before it would otherwise look like the
  key forgotten here, and its record would be deleted everywhere. The lists go out in the order they
  were read (`keysMu`). Nothing syncs before the core's first list, which an empty one would read as
  every key forgotten.
- **No iCloud without the container in the signature.** `CKContainer(identifier:)` raises
  otherwise, and a build can lack it unnoticed: the first builds with iCloud were signed with the
  wildcard profile and no entitlements, on the Mac and the iPad alike (2026-10-23), because
  XcodeGen writes each entitlements file from `entitlements.properties` in `project.yml` and had
  overwritten the hand-written files with empty ones. The entitlements are in `project.yml` now,
  and with them `xcodebuild -allowProvisioningUpdates` made each app its own profile with the
  container. `AppSync.isEntitled` reads the running app's entitlements on the Mac and the embedded
  profile on the iPad and iPhone (a build from the App Store or TestFlight has none and always has
  the container); Settings says when a build is not signed for iCloud.

### 6.8 Hosts from elsewhere: ssh config files and clouds

New Host carries a menu beside it, as Termius's does (Kennt, 2026-10-25): New Group, Import from SSH
Config, and the clouds — DigitalOcean and AWS; Azure later. Everything it adds is an ordinary host
in the book, so Running, the listing keys, the logos, groups and their Through work for it
unchanged.

**Import copies hosts of an ssh config file into the book, resolved.** On the Mac the list is
`~/.ssh/config`'s, already read (§5.2); on the iPad and iPhone, which have none, it is a file the
user picks, read by the core's parser (`ListHosts.path`). Each host is copied with what ssh would
take for it — its HostName, User, Port and ProxyJump — not its alias, since the alias means nothing
on a device without the file. A host already in the book (the same address, user and port) is shown
as added and not copied again, and a config host copied into the book leaves the Mac's "From
~/.ssh/config" section, so it is not shown twice. IdentityFile is not copied: the device key logs in
on every device (§5.2). *Turned down:* Termius's CSV — Termius imports one but documents no export
to it (2026-10-25); its command-line tool writes an ssh config, which Import reads.

**A cloud is an inventory in the book, and its machines are hosts with ids of their own making**
(Kennt, 2026-10-25). An inventory (`CloudInventory`: provider, name, its group, the login user,
public or private addresses, AWS's regions, machines the user removed) syncs like a group. Listing
it gives the provider's machines; each becomes a host whose id is made from the inventory's and the
machine's (a SHA-256 of both, as a UUID), so two devices listing the same account make the same
hosts, and a sync of the one meets the other as the same record. A listing changes only what it
differs on, keeping `modified`: the address (a machine stopped and started gets a new one), the name
while the user has not renamed it, and the system when nothing better is known; what the user set —
label, user, kind, colour, group — stays. A machine no longer listed is removed, with its forwards
and favourites. A host the user removes is remembered in the inventory and not listed again, since
it would come back at the next listing. Removing the inventory removes its hosts, its group and its
credentials.

**A machine whose address is a host the user already keeps adopts that host** (2026-10-25). Adding
DigitalOcean made a second card, "ubuntu-s-2vcpu-…", beside the Mac's "CalidaLab", which is that
droplet. The adopted host keeps its id, name, user and group (one in no group joins the cloud's),
and is the user's: a machine gone, or the inventory removed, lets go of it — it stays, no longer a
cloud's — where a host the listing made is removed. A host is found by its machine before its made
id, an adopted one first, so a host adopted on one device and made on another before they synced are
one host after the next listing.

**The credentials live in the Keychain, and sync through iCloud Keychain** (Kennt, 2026-10-25: for a
read-only token). One generic-password item per inventory (service `ai.calidalab.sdterm.cloud`, the
inventory's id), synchronizable, in the data-protection keychain on the Mac too, which its
provisioning profile allows (`8677QL77VJ.ai.calidalab.sdterm`, the iPad's application identifier as
well, so both reach the same items). They never enter the core: the listing is Swift's, over
URLSession, and a token never crosses the boundary (§4.2) or reaches the host book or CloudKit. A
device without them (iCloud Keychain off) shows the inventory's hosts as synced and says it cannot
list. Neither provider can say what a token may do — DigitalOcean has no endpoint that lists a
token's scopes — so the sheet asks for a read-only one and says how to make it (DigitalOcean: custom
scopes, `droplet:read`; AWS: an IAM user allowed `ec2:DescribeRegions`, `ec2:DescribeInstances` and
`ec2:DescribeImages`). *Turned down:* probing a token with a write that must fail, which would show
in the account's audit log as an attempt to change it.

**No SDK: each provider is a few REST calls.** DigitalOcean: `GET /v2/droplets`, a page of 200 after
another. AWS: EC2's Query API, `DescribeRegions`, then `DescribeInstances` in each region (pages by
NextToken) and `DescribeImages` for the images in use, signed with Signature Version 4 written here
(CryptoKit's HMAC-SHA256) and checked against the AWS signing test suite. *Turned down:* the AWS SDK
for Go, whose EC2 package alone would add tens of megabytes to SDCore, and would put the credentials
in the core.

**What a machine is follows from what the provider says.** Its system's logo from DigitalOcean's
image distribution, or the name of AWS's image (`ubuntu/…`, `al2023-ami-…`, `debian-…`); its login
user from the inventory, else the provider's custom: root on DigitalOcean, and on AWS the image's —
ubuntu, ec2-user, admin for Debian, rocky, fedora. Its address is the public one, else the private
one, or the private one always when the inventory says so (reached through the group's Through).
Terminated machines are left out; stopped ones are listed, without an address until they run. Each
device with the credentials lists when the Hosts page shows and its last listing is five minutes
old, and when asked (Refresh in the group).

### 6.9 Teams

> Proposed with Kennt, 2026-10-26, and begun the same day (Kennt: "팀구현 시작해"). Built: joining a
> shell to watch and taking its keyboard; a group shared with a team, by invitation, with its
> roles; its members' keys let in host by host, as tagged lines read back from the host, each change
> listed with its fingerprint; no key changed by itself on a team's host someone else shares, nor on
> any host before iCloud is read; this release's rule, said where people decide: a member let in
> may do anything the host's account may. Not yet: a team's snippets, and members on accounts of
> their own (proposed in [TEAM-ACCOUNTS.md](TEAM-ACCOUNTS.md)).

Termius's Team plan shares a vault of hosts, keys and snippets among its members, each with a role
(Can view, Can edit), and lets them share a terminal live, seeing who is connected to what. Its
members are Termius accounts. sdTerm would offer the same two things, a shared host book and a
shared shell, with no account and no server of its own (AGENTS.md, Security).

**Who someone is comes from their Apple ID; whether they may log in, from the host.** Devices of one
Apple ID are one person; a team is the people a CloudKit share was accepted by. The share names
people and grants nothing on a host: the host's account and its `authorized_keys` decide who logs
in, as without teams. A keeper never sees an Apple ID, so what a client says about who it is stays a
claim, good for showing names, never for letting anyone in.

**A team's owner is named to its members by the share's metadata, not the share.** The share a
member reads names every participant but its owner, whom it leaves with an empty name and no
contact; the share's metadata (`CKShare.Metadata.ownerIdentity`), which the invitation showed and
which a member can fetch again by the share's link at any time, names them, with their Apple ID's
name and address. A member's device fetches it once per team in a run when the owner is unnamed,
and on accepting takes it from the invitation; the book keeps a name once known, so a share read
again before it is does not take it away. The group's line then says "Yongsoo Kim's team", and the
owner's address where iCloud gives no name. *Evidence:* Robin's iPad, 2026-10-27: the share's
owner had an empty name and no contact, its metadata's owner "Yongsoo Kim" and his address; the
line said "A team". *Turned down:* the owner writing their own name in the team's zone — a claim,
where iCloud's is known.

**A team's vault is a group, shared whole as a CloudKit zone** (Kennt, 2026-10-26: a group shared,
not a vault switched to). Share… on a group's page makes the group a team's: the group and its hosts
move from the user's own zone to a zone of their own, `team-<group id>`, in the owner's private
database, shared by a `CKShare` of the whole zone; the people it is shared with find it in their
shared database. One `CKSyncEngine` per database follows them, each zone with a ledger of its own,
and the same rules for conflicts as the user's own zone (§6.7). A host moved into the group joins
the team, and moved out leaves it. *Turned down:* a vault the Hosts page switches between, as
Termius's: a second place to look, where a group already names hosts together; and a share per host,
which would ask for an invitation per host.

**A team holds its group and hosts, nothing else for now.** Its hosts' forwards and favourites, the
choice of keeping shells on them, and the snippets that name them stay each user's own. *Changed
from the proposal:* the team's trusted host keys are not shared. A key in the team's zone would be
trusted on every member's device without being checked there, and anyone allowed to change the team
could add a host with a key of their choosing; each device checks a host's key itself, as for one
person's devices it is checked once per account. Snippets for a team come later, with what a team's
snippet may run.

**A group moving zones is a deletion in one and a save in the other.** CloudKit has no move, so the
user's other devices may hear of the two in either order: a host or group of a team removed from the
user's own zone is kept, and a host removed elsewhere no longer takes its forwards, favourites and
snippets' hosts along — the device that removed it removes those too, and their removals sync of
their own (until 2026-10-26 they were removed again on each device that heard of the removal, which
a move would have done to everything of the group's hosts). Ending a team moves its group back to
the user's own zone before its zone is deleted, so nothing of it is lost.

**Invitations go out through the system's share sheet, by email or phone number.** Share… on a
group's page opens the system's sheet on the team's share (`CKShareTransferRepresentation`): the
owner picks people by email address or phone number and sends the link by Messages, Mail or AirDrop,
or copies it; only the people invited can accept it (`specifiedRecipientsOnly`), never anyone
holding the link, and the share is made only when the user picks how to send it. The link opens the
app, which accepts it — the Mac's delegate, and on the iPad and iPhone each scene's delegate
(`userDidAcceptCloudKitShareWith`), which a SwiftUI app has only when it gives one — and the team's
group appears. Once shared, the same button is Manage Sharing…, the sheet on the existing share;
Stop Sharing… ends the team for everyone, and the group stays its owner's; the people it is shared
with have Leave Team…. A member removed, or a team ended, takes the group and its hosts off their
devices. A cloud's group is not shared: its hosts are its account's listing, which a team cannot
make. **An open link is its owner's choice, and is said** (Kennt, 2026-10-26). The system's Copy
Link still offers the owner Allow Anyone with the Link, though the app asks for the people invited
only (seen on the Mac, 2026-10-26); the app leaves that choice to the owner, and while the link is
open the group's page warns them and its card says "link open". *Turned down:* closing an opened
link again by itself, which would undo what its owner chose in the system's own sheet.

**Two roles, CloudKit's own permissions.** The owner chooses, for each person, whether they may
change the group or only view it; the group's page says who it is shared with, or whose team it is
and "view only". A viewer connects to its hosts and opens shells, but changes none of them, adds
none, and moves none in or out — the app does not offer it and the book refuses it
(`HostBook.canEdit`); a change the server refuses anyway is put back as the server has it, since
sent again it would fail for ever. Only the owner deletes the group, which ends the team. A team's
host saved without a user keeps none: each person logs in as their own user, so a first login does
not write one in for everyone. A role is about the group only: what a person may do on a host is the
host account's.

**Keys are never shared: each member logs in with their own device key, let in host by host.**
Termius keeps keys in the team vault; sdTerm keeps §6.7, where no key or password leaves the device
it was made on. A member's device key reaches a host's `authorized_keys` as any device's does, by
one password login (§5.2), or through a teammate who logs in there: each device of someone the team
is shared with to edit publishes its public key in the team's zone (`TeamMemberKey`), and Who May
Log In… on a team's host — offered to whoever may change it — shows each member's device, on or off
the host as the host says now, and puts on and takes off what the user changes, over their own login
(`HostKeys`, `sshc.OtherKeys`). A line put on names the team, the person and the device
("SpectaShell team GPU Lab: Robin Lee on Robin's iPad"), with no options, and ends in its tags (the
next paragraph); the device's own key is never taken off. Removing someone from a host removes their
lines, and no one else's key changes.
*Turned down:* a team key, which every departure would make the whole team replace on every host;
and letting keys in by themselves whenever someone logs in, as listing keys are (§5.3): a key let in
may do anything the host's account may, so a person decides, host by host.

**Who may log in is read from the host, by the tags of the lines the app put there** (a review of
2026-10-26, Kennt). Every line Who May Log In… puts on ends its comment with
`sdterm-team=<group id> sdterm-member=<iCloud user> sdterm-device=<device id> sdterm-kind=login`
(or `listing`; a key someone sent is member `sent`, device its fingerprint), and `HostKeys` reads
back every line tagged with the team. The sheet shows the host's lines, not the records: a device
replaced, or a key made anew, leaves its line on the host, which the sheet lists and takes off at
the next save; a member who left the team, whose records are gone, is still listed there and goes
unless kept. A member let out goes by member (every line tagged with them, so one put on since the
sheet read the host goes too); a single line by its key, among the team's tagged lines only. Only
lines tagged with the team are ever taken off: never the owner's own keys, a line put on by hand, or
the device's own key, whatever the app asks, and a line to add that is not tagged with the team is
refused by the core. The tags are the comment's last fields and only they: a member names their own
device, so the app takes out of a name whatever would read as a tag, and the core reads tags from
the end. *Evidence:* the first build removed a member by the keys their records held (2026-10-26); a
device replaced or a key made anew left its old line on the host for good, and a member who left
took their records with them. *Turned down:* removing by blob from the records, for that reason;
and a ledger of what was put where, kept in iCloud, which the host's file would contradict as soon
as anyone edited it.

**Every key a save puts on or takes off is listed first, with its fingerprint; a changed key is
marked.** Each device row shows its key's fingerprint (SHA256, as OpenSSH prints it), and the sheet
lists what saving adds and removes, each with its fingerprint, to compare with the one the person's
device shows in Keys. A device whose line on the host holds another key than it publishes now is
marked, with the fingerprint the host holds: saving puts the new key in place of the old, so the
owner checks the person made it anew. A device whose key is on the host in a line not its own (put
on by hand, or as someone else's) is left as it is: adding would change nothing, and taking it off
is not the sheet's to do.

**A team's host someone else shares gets no key by itself** (the same review). On the account of a
host of a team someone else shares, the core offers no device key after a password login and puts on
no listing key, at a login or when more arrive: who may log in there is the owner's to say, in Who
May Log In…. Only the user's own revoked keys come off there by themselves (§6.7). The app tells the
core those hosts (`SetTeamHosts`) at launch, before any terminal opens, and when they change; the
core knows them by route (`sshc.RouteKey`), as it logs in, so the same account reached by another
name — an alias of ~/.ssh/config, a saved host of the user's own — is left alone too. Until the app
has said them whole, every host's keys are left alone (fail closed): a pane restored at launch that
connects first, or a device that has not yet read its teams from iCloud — new to a team, or started
offline — must not write to a teammate's account for not knowing it is one. The list is whole once
iCloud has been read in the run (`catchUp` finished; `SetTeamHosts.complete`), or at once when
nothing syncs (sync off, no iCloud account). While keys wait, the sidebar's device row says "Keys
wait for iCloud" and Settings' iCloud section "Keys on Hosts: Waiting for iCloud". A device key not
offered then is offered at the next login; listing keys held back are judged by the list when it
comes, over the open connections, and judged again as each starts to go on, so a list that comes
meanwhile still keeps one off a teammate's account
(`TestAPaneRestoredBeforeTheTeamsHostsAreKnownPutsNoKey`,
`TestListingKeysHeldBackAreJudgedByTheTeamsHostsWhenTheyCome`). *Turned down:* a flag on each
Destination, which every place that makes one would have to set — a restored pane, the file manager,
Running's listing — and one missed would write to a teammate's account.

**This release trusts a member let in on a host with its whole account** (Kennt, 2026-10-26, after
a review). A member let in logs in as the host's account, so they can do anything it may: read its
`~/.ssh`, reach its keepers' sockets (0600, the account's own), list every kept shell with its last
lines (`spectashell-keeper list`), and watch or take any of them. *Evidence:* on 2026-10-26 Robin's
iPad, let in on the GPU box as kennt, watched Kennt's shell and took its keyboard, and opening its
card the usual way takes it over. So the app says it where people decide — the sheet that shares a
group (TeamShareSheet) and Who May Log In… — and hides nothing. *Turned down:* hiding the owner's
shells from members in Running, which would look like a protection and be none. Keeping members
apart takes an account of their own on each host; its design is
[TEAM-ACCOUNTS.md](TEAM-ACCOUNTS.md), proposed.

**Who published a key is iCloud's to say, not the key's.** A key is offered only when iCloud says
the same user made its record and last changed it (`creatorUserRecordID`,
`lastModifiedUserRecordID`), and that user is in the team now; the record's own fields are never
believed, since anyone allowed to change the team could write another's name, or put their own key
in another's record — whose creator stays the other's. Another key is shown, not offered. A member
who may only view the team cannot write in it, so cannot publish a key: their group page offers Send
My Key…, which sends the key by Messages or Mail, and Who May Log In… takes a key pasted in.

**A member let in gets their listing key too** (Kennt, 2026-10-26: Robin's iPad watched Kennt's
shell only while it had a connection to the host). Each member's device publishes its listing key
with its device key, and Who May Log In… puts it on beside it, restricted by the host as every
listing key is (`restrict,command=… list`, §5.3; `HostKeys.add_listing`), so the member's device
lists the host's kept shells — and watches one — with no connection of its own. A member let in
before their device published it gets it at the next save, which the sheet then offers; letting a
member out takes every line of theirs off. The app never writes the restriction itself: the core
does, from a plain key, so no line with options reaches a host from a member's record.

**A second device of the same person takes the shell over; another person joins it.** A shell has
one size. One person looks at one device at a time, so their shell follows the device in their hand
and the one before lets go, as now (§5.3, KEEPER.md §2). A teammate joins instead: the keeper serves
several connections, one of which holds the keyboard, and the shell has its size; the others watch,
drawn at that size (scaled down or bordered on a smaller screen), and may ask for the keyboard.
*Turned down:* tmux's rule, the smallest attached screen's size for everyone, which narrows the
shell of whoever types to the iPhone that only watches. The same watching serves one person too: a
second device may look at a shell without taking it, a long build followed from the sofa.

**Joining is a keeper protocol addition, and a client that does not ask to join still takes over.**
Like TakenOver and Size (KEEPER.md, history), it adds to protocol version 1 without changing it: a
client that says nothing of joining behaves as today, and a client from before never meets frames it
does not know.

**A keeper is joined through a second socket, `<id>.join`, not by a frame on the first.** The first
socket takes the keeper over the moment a client connects, before the client has said anything, so a
joiner announcing itself there would already have taken the shell; and a keeper from before would
skip the announcement. A second socket decides at connect, and a keeper from before has none, so
joining it fails before it takes anything (KEEPER.md §2.1). *Turned down:* taking the keeper over at
a connection's first frame instead of at connect, which changes what the first socket means and
still lets a joiner take an earlier keeper.

**A watcher never slows the shell of whoever types.** With one client the keeper wrote under its
lock, so a slow client slowed only itself; a teammate watching over a slow link would then hold the
holder's shell back. Each connection is written from its own queue: the holder still holds the
program back as its socket did, and a watcher that falls 4 MiB behind is closed and joins again with
a replay (`engine/keeper/peer.go`; `TestASlowWatcherDoesNotHoldTheShellBack` writes 12 MB past a
watcher that reads nothing).

**A watcher draws the holder's screen whole.** Its screen keeps the holder's size, which the keeper
sends whenever it changes; the pane scales it down to fit when it is larger, so an iPhone watching a
Mac's 200-column shell sees all of it (TerminalViewCore.fitsScreen), and on the iPad and iPhone it
holds no keyboard while it watches. Its own size is only told to the keeper, for when it takes the
keyboard.

**Watching is reached from what the user already has.** A Running card of a shell kept elsewhere has
Watch in its menu, beside opening it, which takes it; a pane whose shell another device took over
offers Watch beside Take Back. A watching pane says who has the keyboard, with Take Keyboard, and
does not dim. It is saved as watching and joins again at the next launch, and a lost link joins
again too — it never takes the keyboard back by itself, so a teammate holding it keeps it — and
closing it only leaves: its shell is never hung up, also not later by a close made while its link
was lost.

*Built 2026-10-26*, members' keys: `sshc/otherkeys.go` (`OtherKeys`; its tests), the core's
`HostKeys` (`bus/otherkeys.go`; `TestATeammatesKeyGoesOnAHostAndComesOffAndThisDevicesStays`), the
record (`TeamMemberKey`, `SyncedItem.memberKey`), publishing (`AppSync.publishOwnKeys`) and Who May
Log In… (`LetInSheet.swift`). Sharing a group: the zones and their ledgers (`Sync/SyncZone.swift`,
`CloudSync.swift`; `SyncTests`), the book's teams (`Hosts/Teams.swift`; `TeamsTests`), the app's
partition of its items and the invitations (`AppSync.swift`, `ConnectModel.swift`,
`TeamControls.swift`; `TeamsSyncTests`). Joining a shell: the keeper (`engine/keeper/peer.go`,
`keeper.go`, `protocol.go`, `client.go`; `join_test.go`), the relay (`spectashell-keeper join`), the
terminal (`termhost` Watch, Take, OnPresent), the core (`TerminalOpen.join`, `TerminalTake`,
`TerminalPresent`, `keeperssh.Join`; `bus/join_test.go`, on a host and on this Mac), the views
(`TerminalPaneView.watching`), and the app (`TerminalHandle.watching`, `SavedPane.watching`, Watch,
Take Keyboard; `WatchingTests`).

**A teammate can join only a keeper whose socket they may reach.** A keeper's folder is its user's
alone (0700, §5.3). A team that logs in to one shared account (`deploy@host`) can join with nothing
more. A team whose members have accounts of their own needs the keeper to let other users in, which
is a design of its own — a socket shared with a Unix group of the team, checked as strictly as the
folder is now — made when such a team asks, and never a socket open to every user of the host.

### 6.10 Help

**The user help is Markdown in `Docs/help`, shown in the app as SiliconDesk's Help Viewer shows its
documents** (Kennt, 2026-10-27: "SD 의 help처럼"). The page beside the documents has a search field
over the list of documents in their groups — Using SpectaShell, the start page; Guides; Reference —
and the document drawn from its Markdown, with Back and Forward above it. `Docs/help/contents.md`
is the list: each `##` heading a group, each link under it a document. The folder is bundled as the
app's `help` (`client/project.yml`), so the documents read in the app are the ones GitHub shows,
and a document's third line, the repository's author line, is shown as "Calida Lab · Last updated:
<date>", as sdhelp shows its user help (SiliconDesk `Docs/apps/sdhelp.md`). It is reached from the
sidebar's foot on the Mac and the iPad, from Settings on the iPhone, and from the Help menu — the
Mac's SpectaShell Help and the iPad's, Command-? on both. The window keeps its place in it
(`WindowModel.help`), with the heading as well as the document for Back and Forward.

- **Links are the viewer's.** `#anchor` scrolls to a heading (GitHub's anchors); a link to another
  document of the help opens it at its heading; a Markdown file the help does not hold (a design
  document) is said so in an alert, never shown empty; anything with a scheme goes to the system.
- **Search by words, through the whole text**, as sdhelp's: the documents whose title or text holds
  every word typed, in their order — the answer to "where is the listing key" is usually in a
  paragraph.
- **The keys the help writes are the menu bar's, checked both ways.** Keyboard shortcuts lists, menu
  by menu, every item that has a key, as the menu has it, and any item a document names in bold
  with its keys — **New Tab** (Command-T) — has those keys (`HelpTests`). The help is written as
  SiliconDesk's is, with the keys in its sentences, and a test keeps it true when a key moves.
- **The documents keep the repository's form, checked.** Every document of the folder is listed and
  every one listed is there, each has its title and author line, every link leads to a document and
  heading that exist, prose is wrapped at 100 columns and no code span is broken
  (`client/sdTermKit/Tests/HelpBookTests`).
- **The renderer is SiliconDesk's** (`HelpBook/MarkdownDocument.swift`, the app's
  `HelpMarkdown.swift`): swift-markdown's blocks, the text drawn by the platform's text view so it
  selects and its links act as links, in sdTerm's colours.

*Turned down:* the first build's topics written as Swift strings, with the shortcuts read from the
menu bar as the page was drawn (2026-10-27): a page of cards, not documents a reader can follow,
link between and find a paragraph in, and help that only the app could show.

## 7. What comes from SiliconDesk

Counted 2026-10-23 at SiliconDesk `28a42e2`. *Copy*: taken as it is (names and branding changed).
*Adapt*: taken, with the change named. *Reference*: its rules are kept, the code rewritten because
what it is written against (the widget tree, the session) does not exist here.

### 7.1 Go

| SiliconDesk | Lines (with tests) | sdTerm |
|---|---|---|
| `host/internal/term` | 5,001 | **Copy.** The emulator. Change XTVERSION's `SiliconDesk` and keep `sdterm_started` (the shell scripts' option) |
| `host/internal/termhost` | 819 | **Adapt.** Reads a `Link` (§3.2) instead of `*keeper.Conn`; `TERM_PROGRAM` given by its user, not built in; frames unchanged |
| `host/internal/keeper` protocol, keeper, tests | 937 | **Copy**, then grow: the `Info` frame, the description file beside the socket, directory refresh (§5.3) |
| `host/internal/keeper/client.go` | 203 | **Adapt.** A connection over any stream (an SSH channel), not only a Unix socket |
| `host/internal/shellinteg` and its scripts | 768 | **Copy.** Paths become `sdterm`'s |
| `host/internal/paneinfo` | 642 | **Copy** for Linux hosts, into the keeper; a Mac reader is new (§5.1) |
| `host/internal/ports` | 449 | **Copy**, into the keeper (Linux) |
| `host/internal/sshconfig` | 366 | **Copy.** The Mac's host book |
| `host/internal/paths` `EnsurePrivateDir` | ~30 | **Copy**, into the keeper: the socket folder must be the user's own (§5.3) |
| `host/internal/session/terminal.go` pacing | ~40 | **Adapt** into SDCore (§3.1) |
| `apps/terminal/restart.go` resume, `termpaths.go` path reading | ~150 | **Adapt.** Claude Code's resume command, printed paths |
| `apps/terminal/layout.go`, `attention.go`, `hosts.go`, `snippets.go`, `triggers.go`, `settings.go` | 1,693 | **Reference.** Rules for §6 in Swift; `hosts.go`'s scripts copied |
| The rest of `apps/terminal` and `session` | ~3,700 | Not taken: widget tree and desktop session |

### 7.2 Swift

| SiliconDesk | Lines | sdTerm |
|---|---|---|
| `TerminalModel`, `TerminalCommands` | 623 | **Copy.** `apply` and `markClosed` become visible to the module that feeds frames |
| `TerminalRenderer`, `TerminalFonts`, `TerminalPreferences`, `TerminalPrompts`, `TerminalLinks`, `TerminalPasteHistory`, `TerminalPointerRecognizer` | 1,256 | **Copy** |
| D2Coding (`D2Coding.ttc`, its OFL licence) | 8.5 MB | **Copy**, whole and unmodified, as its licence requires |
| `TerminalViewCore`, `TerminalNSView`, `TerminalUIView` | 2,188 | **Adapt.** The engine's own small menu item type in place of SiliconDesk's `DeskMenuItem` (its builder and platform menus come from `DeskMenu.swift`'s portable part, ~250 lines, renamed); drop `DeskCursorHold`, `DeskCommands.isReserved`, `joinedWindow`; rename the `desk*` actions |
| `TerminalKeyRow` | 274 | **Adapt.** Snippets and hosts from the app; scrolls on the iPhone |
| `TerminalTheme` | 178 | **Adapt.** Automatic follows the system, not Motif's palette |
| `TerminalFind` | 445 | **Adapt.** One per window or tab group instead of per `WindowModel` |
| `TerminalScrollBar` | 245 | **Adapt.** Its state and geometry kept; drawn as the platform's overlay scroller |
| `TerminalDrop` | 68 | **Adapt.** Quoting kept; drops are local files (Mac) or uploaded to the host's Downloads over SSH |
| `TerminalWidget` | 411 | **Reference.** Its `configure` wiring and the two representables are the template for sdTerm's pane view |
| `DeviceIdentity`, `DeviceOwner` | 307 | **Copy.** Keychain names become sdTerm's |
| `KnownHosts` | 81 | **Reference.** Its rules move to SDCore (§5.2), the file format kept |
| `SessionInstaller` | 239 | **Reference.** Its install steps, rewritten in Go for the keeper (§5.3) |
| `HostBook` | 174 | **Adapt.** Gains the login and jump fields |
| `ConnectView`'s fingerprint text, `HostKeySheet`, `PasswordSheet` | — | **Adapt** to native sheets |
| `SSHConnection`, `Tunnel`, `BrowserProxy`, `SSHTransport` | 1,284 | Not taken: SSH is SDCore's (§3.1) |
| `KeyboardFocus`, `DeskCursorHold`, `StyleManager` (except its Terminal section) | — | Not taken |
| For M7: `NativeCollection`, `NativeCollectionUIKit`, `HostQuickLook`, `DragAndDrop` | 2,451 | **Adapt** for the file manager (§5.6); `apps/sdfile` and `folders.py` are **Reference** |

The tests come with their code: the emulator's, the keeper's and shell integration's in Go;
`TerminalModelTests`, `TerminalRenderTests`, `TerminalFindTests`, `TerminalPathLinksTests`,
`TerminalPromptsTests`, `TerminalPreferencesTests`, `TerminalScrollBarTests` and `TerminalDropTests`
in Swift, with the find-and-links and paste-history tests adapted like their code.

In all, about 9,400 lines of Go (with their tests) and 5,800 of Swift (and about 1,500 of its
tests) come over copied or adapted. What is new: SDCore's message layer and SSH client, the Mac's
process reader, the keeper's new commands, and — the largest part — the app around the views:
windows, tabs, settings, the host book and the iPhone's layout.

## 8. Repository and build

```text
sdTerm/
├── AGENTS.md, CLAUDE.md, README.md, CHANGELOG.md
├── Docs/                      this design; one document per part as it is built
├── engine/                    THE TERMINAL ENGINE AND THE KEEPER — submodule kennss/spectashell-keeper,
│   │                          Go module github.com/kennss/spectashell-keeper (§3.2)
│   ├── proto/terminal.proto   frames, input, events (shapes from SiliconDesk, the engine's package)
│   ├── term/                  the emulator
│   ├── termhost/              a terminal: emulator, Link, frames, pacing
│   ├── keeper/                the keeper, its protocol, its client, the local link
│   ├── shellinteg/            shell integration and its scripts
│   ├── paneinfo/              what runs in a shell, its ports (Linux /proc; Mac libproc)
│   ├── telnet/                telnet, as a codec and a terminal's link
│   ├── host/                  the keeper program's packages: hostkeeper, hostboot, procs, pages,
│   │                          console
│   ├── cmd/spectashell-keeper      the keeper program
│   ├── Docs/KEEPER.md         the keeper protocol
│   └── scripts/               build-keeper.sh
├── core/                      THE APP LAYER — Go module github.com/kennss/sdTerm/core
│   ├── proto/core.proto       connecting, questions, the host book (imports terminal.proto)
│   ├── internal/sshc          SSH: login, host keys, jumps, shells, exec, SFTP; the SSH links
│   ├── internal/sshconfig     ~/.ssh/config
│   ├── internal/install       putting spectashell-keeper on a host
│   ├── internal/keeperssh     running spectashell-keeper's commands on a host over SSH
│   ├── internal/bus           the messages to and from the app
│   └── cmd/sdcore             the C archive's exports
├── client/
│   ├── TerminalKit/           THE ENGINE'S SWIFT PACKAGE — model, views, renderer, find, links,
│   │                          fonts, themes, key row, the generated messages
│   ├── sdTermKit/             the app layer's package: SDCoreBridge, Identity, Sync
│   ├── sdTerm/                the app: Mac and iOS targets
│   └── project.yml            XcodeGen; the Xcode project is generated, never committed
├── buf.yaml                   the protobuf workspace: the engine's module and the app layer's
└── scripts/                   build-core.sh (the xcframework), check.sh,
                               check-licences.py, gen-swift.sh, protoc-gen-swift.sh,
                               take-from-silicondesk.py
```

The engine is a Go module and a Swift package of its own, with their own `go.mod` and
`Package.swift`, not a set of directories inside the app's: a module cannot import what it does not
require, so the direction of §3.2 holds by construction. The Go module is a repository of its own
(§3.2); the app layer requires it by the submodule's path (`replace … => ../engine`).

- **Builds.** `scripts/build-core.sh` builds `SDCore.xcframework` (§4.1);
  `engine/scripts/build-keeper.sh` builds `spectashell-keeper` for Linux x86_64 and aarch64 (static,
  no cgo) and the Mac (arm64 and x86_64, signed with the app), with their checksums (§3.2). The Mac
  app carries the Mac keeper for its own shells and all four for hosts, gzipped; the iOS app carries
  the four.
- **Generated files** are committed, as in SiliconDesk: the protobuf code for Go and Swift from
  `proto/` (buf). The xcframework and the Xcode project are not.
- **Tests.** `cd core && go vet ./... && go test -race ./...`; `cd client/sdTermKit && swift test`;
  `scripts/check.sh` runs both, and CI runs the Go side on every push.
- **The model and views are one Swift module** (`TerminalKit`), so SiliconDesk's `internal` types —
  `TerminalViewCore`, `TerminalTheme`, `TerminalFind` — stay internal; what the app needs (a pane
  view, the model, settings) is made public deliberately, as the engine's interface.
- **Identifiers.** The bundle id is `ai.calidalab.sdterm`, after SiliconDesk's
  `ai.calidalab.silicondesk`.

### 8.1 Licences

**Only permissive licences, so sdTerm can be sold** (Kennt, 2026-10-23; the engine is no longer sold
on its own, §3.2). A GPL or AGPL library anywhere in the app would bind the whole of it to that
licence, and one slips in easily — SnowChat's client is AGPL.

- **Allowed:** MIT, BSD (2- and 3-clause), Apache 2.0, ISC, zlib, and public domain. Fonts under the
  SIL Open Font License 1.1, which binds only the font itself: it may ship inside a paid app, whole
  and unmodified, and may not be sold on its own.
- **Not allowed:** GPL, LGPL and AGPL of any version, SSPL, the Commons Clause and other
  no-selling terms, and anything without a licence. Anything else (MPL, EPL, CC-BY-SA) only with
  Kennt's yes, written down here.
- **Checked at every build, not once.** `scripts/check-licences.py` reads every Go module the
  modules require (`go list -m all`, each module's licence file) and every pin in the Swift
  packages' `Package.resolved`, and fails on one that is not on the allowed list or not known to
  it; `scripts/check.sh` and CI run it. Adding a dependency means adding its licence to the list, in
  the same commit.
- **Code is not taken from GPL terminals.** kitty and iTerm2 are GPL: sdTerm may follow their
  *behaviour* (protocols, the way shell integration is injected), as SiliconDesk does and says in
  its notes, but copies none of their code. VS Code and Ghostty are MIT; their code could be taken
  with its notice, though none is today.

Checked on 2026-10-23, for what §3 to §7 name:

| Component | Licence |
|---|---|
| Go standard library and toolchain runtime | BSD-3-Clause |
| `golang.org/x/crypto` (with `ssh`, `ssh/agent`, `ssh/knownhosts`), `x/sys`, `x/text` | BSD-3-Clause |
| `google.golang.org/protobuf` | BSD-3-Clause |
| `github.com/creack/pty` | MIT |
| `github.com/pkg/sftp` and its `github.com/kr/fs` | BSD-2-Clause, BSD-3-Clause |
| `github.com/BurntSushi/toml` (only if sdterm's TOML files are imported) | MIT |
| `apple/swift-protobuf` | Apache 2.0 |
| `swiftlang/swift-markdown` (Help's Markdown, §6.10) | Apache 2.0 |
| `swiftlang/swift-cmark`, swift-markdown's parser | BSD-2-Clause and MIT, both in its COPYING; the CommonMark spec in its tests, not built into the app, is CC-BY-SA 4.0 |
| Sparkle 2 (Mac updates) | MIT; inside it bsdiff (BSD-2-Clause), sais-lite (MIT), orlp/ed25519 (zlib) |
| D2Coding | SIL OFL 1.1 (font) |
| Simple Icons 13.21.0, the systems' logos (`client/Icon/OS/`, 2026-10-25) and the clouds' (`client/Icon/Providers/`) | CC0 1.0 (public domain); the marks drawn stay their owners' trademarks |
| The AWS signing test suite's cases (`awslabs/aws-c-auth`, in sdTermKit's CloudTests only, not shipped) | Apache 2.0 |
| SiliconDesk's code taken (§7) | Kennt's own: all 72 commits touching it are his, with no co-author or sign-off trailers from anyone else, so he may license it as he likes; its shell scripts follow kitty's injection technique, in code of their own |

### 8.2 Distribution

- **The Mac app is notarized and updates itself with Sparkle 2** (Kennt, 2026-10-23), as
  SiliconScope does: an EdDSA-signed appcast, its `SUFeedURL` and `SUPublicEDKey` in Info.plist.
  sdTerm's repository is private, so its GitHub releases are not public: the appcast and the disk
  images are served from calidalab.ai, behind Cloudflare like the other sites. The CloudKit
  entitlement needs a Developer ID provisioning profile in the app (§6.7).
- **The iPad and iPhone app** goes through TestFlight, then the App Store.
- **When:** M6, and only when Kennt calls it.

### 8.3 Price

**The Mac app is free; the iPad and iPhone app is $24 once per major version, after a 14-day
trial** (Kennt, 2026-10-23).

- **Why the Mac is free.** The Mac has good free terminals — Ghostty (MIT), iTerm2, Terminal — and
  sdTerm's difference shows most when a shell started on the Mac carries on on the iPhone. A free
  Mac app is the way in to that. It also removes everything a paid Mac app needed: licence keys
  and a service to sign them, checking App Store purchases on the Mac, guideline 3.1.3(b)'s
  multiplatform exception, and a Mac trial. The Mac app has every feature, no licence and no
  trial.
- **The iPad and iPhone**: a free download with one non-consumable purchase, $24, which opens both
  (universal purchase). *Turned down:* $2 a month and $15 a year beside it. Twelve months cost as
  much as owning it and a year and a half of the yearly price does too, so nearly everyone who does
  the sum buys it outright; and a subscription is hard to justify for an app with no server of its
  own and no cost per user — the complaint Termius's subscription draws.
- **It is bought per major version, and never called "lifetime".** $24 buys sdTerm 1 for good,
  with every 1.x update; a later sdTerm 2 is offered to sdTerm 1's buyers at half price. So the
  store text says exactly that from the first day — "sdTerm 1: yours to keep, with all 1.x updates;
  sdTerm 2 at 50% off for owners" — and never "lifetime" or "forever", which a paid 2.0 would
  break. The App Store has no paid upgrades: sdTerm 2 would be a second non-consumable in the same
  app, with an upgrade product at half its price that the app offers only to those who own sdTerm
  1, and what sdTerm 1 unlocked stays unlocked for its owners after 2.0 ships. The details wait for
  a 2.0.- **The trial** is App Store guideline 3.1.1's form for apps without subscriptions: a
  non-consumable at price 0 named "14-day Trial", and before it starts the app says how long it
  lasts, what stops when it ends and what the purchase costs, in so many words: "Try everything
  for 14 days. When the trial ends, the shells already running keep working; opening a new shell
  or connection needs sdTerm 1 ($24)."
- **The trial's start and "now" are both guarded against the device's clock.** Its start is the
  trial transaction's purchase date, signed by the App Store, so deleting and reinstalling the app
  does not start it again: one trial per Apple ID. But a signed start alone does not stop a clock
  set back, since the days left are counted to "now". "Now" is therefore the latest of the
  device's clock, the newest signing date of any App Store record the app has (each transaction
  and `AppTransaction` carries one), and the latest time the app has already seen, kept in the
  Keychain, so setting the clock back never gives days back.
- **When the trial ends, nothing that runs is taken away.** Panes already open, and shells kept in
  keepers — on the Mac reached from the iPhone, on hosts — stay usable: seen, typed into, closed,
  attached again after a relaunch. What needs the purchase is opening a new shell or a new
  connection. A training run or a Claude Code session left overnight is never locked out by a
  date. During the trial nothing nags: the days left are shown in Settings, and the purchase is
  offered when a new shell is asked for after the end.
- **StoreKit 2 on the device, and nothing else**: `Transaction.currentEntitlements` and its
  updates, verified by StoreKit. No receipt server, no account, no iCloud record — the Mac has
  nothing to unlock. It is the app layer's, not the engine's (§3.2).
- **Family Sharing is on for the purchase** (recommended; Kennt to confirm before M6, since the
  App Store does not let it be turned off once on). A family with several iPads gets it on each —
  Kennt's son's included — and at this price the good will is worth more than the sales.
- Apple keeps 15% under its Small Business Program, so $24 on the App Store is about $20.40.

## 9. Milestones

Each is done when what it names works on a real device, and its tests pass.

| | What | Done when |
|---|---|---|
| **M0** | The skeleton: the repository as in §8, the engine and the app layer as separate modules and packages (§3.2); the engine's emulator, termhost, `Link` and local keeper, with `engine/Docs/KEEPER.md`; the xcframework; the model and views copied into `TerminalKit`; the licence check (§8.1); a Mac window with one local shell | zsh runs in it, Korean input composes, the window survives quitting the app and comes back with its screen; frame cost measured (§3.1); a Go panic and a nil dereference leave named Go frames and the runtime's report (§4.4) |
| **M1** | The Mac terminal: tabs, splits, menus and keys, Settings, find, links, drops, paste history, scroll bar, shell integration, attention and notifications, coming back after a restart | Kennt works in it in place of sdterm for a day; `ssh` to the NAS on the LAN works from a local shell, and still after an update (§5.2) |
| **M2** | SSH in SDCore: host book (with `~/.ssh/config`), login chain, host keys, jumps, plain shells | The GPU box, the NAS and a host with an RSA key and a one-time code all open from the Mac |
| **M3** | Keepers on hosts: install, start, attach, list, take-over, `Info`, shell integration, Claude Code's resume after a reboot | A Claude Code session on the box survives Wi-Fi off and on, the Mac sleeping, and the app being replaced by a new build |
| **M4** | The iPad: scenes, tab strip, splits, key row, hardware keyboard, device key with Face ID, background and return; iCloud sync (§6.7) | On the iPad Pro (2nd generation; Kennt, 2026-10-23: sdTerm is tested there, the iPad Pro M5 runs SiliconDesk's UI tests), the box's keeper opened from the Mac carries on, and a host added on the Mac is there; a keeper's pane is back within 3 seconds of returning to the app (§5.4) |
| **M5** | The iPhone: one pane at a time, the switcher, the scrolling key row, find, text size | Claude Code is usable on an iPhone held upright |
| **M6** | Distribution: the Mac's notarized build and its updates (§8.2); TestFlight for iOS; the purchase and the trial (§8.3) | When Kennt calls it |
| **M7** | The file manager for hosts, from sdfile (§5.6) | Kennt sorts ComfyUI's outputs on the box from the iPad, and drags one to Photos |

## 10. Open questions

For Kennt. Settled on 2026-10-23: SSH in Go (§3.1), syncing through iCloud (§6.7), the system's
tabs on the Mac (§6.1), Sparkle (§8.2), the engine's independence (§3.2) and permissive licences
only (§8.1); SFTP in the terminal first and a file manager from sdfile in M7 (§5.5, §5.6); the
Mac free and iOS $24 per major version after a 14-day trial (§8.3).

1. **SiliconDesk's keepers and sdTerm's on the same box.** On a box running SiliconDesk, its keepers
   (`/tmp/silicondesk-<uid>/keepers`) and sdTerm's (`/tmp/spectashell-<uid>/keepers`) speak the same
   protocol but do not see each other. Letting sdTerm reach SiliconDesk's would let an iPhone carry
   on a Claude Code tab opened in SiliconDesk, which has no iPhone client — a real gain. But done
   now it breaks SiliconDesk: taking a keeper over closes the session's connection to it, and
   SiliconDesk's `termhost` reads a connection that ends without an `Exit` as the program gone
   (`OnExit(-1, "")`), so its window would say the shell ended while it runs; and SiliconDesk's
   keepers write no description, so listing them means connecting to each — taking each over.
   *Recommended:* keep the two apart now, and say so; the shared world comes when SiliconDesk takes
   up the engine (§3.2), whose keepers describe themselves and whose clients are told they were
   taken over, not that the shell ended. Then one place for keepers serves both.
2. **mosh's UDP transport.** Out of scope: keepers already keep shells across lost connections,
   and mosh would need its server on every host. Noted because Blink and Termius users ask for it.
3. **Family Sharing of the $24 purchase** (§8.3). *Recommended: on.* Once on it cannot be turned
   off, so Kennt says yes before M6.
4. **Teams** (§6.9). Joining a shell to watch and taking its keyboard, and a group shared with a
   team by invitation, with its roles, and its members' keys let in host by host, are built
   (2026-10-26); a team's snippets come next. Open until a team asks: whether members on accounts of their own must
   join each other's shells, which needs keepers that let other users in.

## 11. Sources

- SiliconDesk, at `28a42e2`: `Docs/apps/sdterm.md` (sdterm's decisions and their evidence),
  `Docs/SDTERM-2.md` (its second stage), `spec/PROTOCOL.md` §7 (terminals, frames, pacing,
  keepers, shell integration), the code named in §7.
- swift-nio-ssh 0.15.0, `Sources/NIOSSH/User Authentication/UserAuthenticationMethod.swift`: the
  authentication methods it offers (`none`, `password`, `publicKey`).
- Build checks of 2026-10-23 (Go 1.27.2, Xcode 27.0, macOS 27.0): SiliconDesk's `internal/term` and
  `golang.org/x/crypto/ssh` v0.58.0 as C archives for `ios/arm64`, the iOS Simulator and
  `darwin/arm64` + `darwin/amd64`, joined into one xcframework and run on the Mac.
- Termius's team features, read 2026-10-26:
  [team vaults](https://docs.termius.com/team-collaboration/team-vaults),
  [team management](https://docs.termius.com/team-collaboration/team-management) and
  [plans](https://www.termius.com/plans).

[sdterm2]: ../../SiliconDesk/Docs/SDTERM-2.md
[sdfile]: ../../SiliconDesk/Docs/apps/sdfile.md
