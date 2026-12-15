# sdTerm — design

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-12-16
>
> Status: **draft for Kennt's review.** The direction and the three decisions in
> [AGENTS.md](../../AGENTS.md) are agreed; everything else here is a proposal until Kennt agrees to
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
([AGENTS.md](../../AGENTS.md)). The iPhone is new: SiliconDesk's client runs on the Mac and the iPad
only.

### 1.2 In and out of scope

| In | Out |
|---|---|
| Everything sdterm has: tabs and splits, the whole history, find, links, drops, OSC 52, the kitty keyboard's first level, Korean input, notifications and agent status, shell integration, a choice of font, the scroll bar, tab information and ports, the host book, snippets, the iPad key row, triggers, paste history, reopening after a restart | Pictures in the terminal (`imgcat`, kitty graphics, sixel), as in sdterm (SDTERM-2.md §1.1) |
| Local shells on the Mac, kept in keepers | Local shells on the iPad and iPhone: iOS runs no shell |
| SSH to any host, with or without a keeper | mosh's UDP transport (§10) |
| The iPhone, with its own layout | A credential vault synced across devices, as in sdterm (SDTERM-2.md §7.4) |
| SFTP in the terminal, and a file manager for hosts and this device from sdfile, two side by side (03-FILES.md §1, 03-FILES.md §2) | A file manager of the Mac's on its own, without a host beside it: Finder's job |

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
   was written at (02-CONNECTIONS.md §1).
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
- **spectashell-keeper** is a small Go program that holds a shell and its last output
  (02-CONNECTIONS.md §3). The Mac app carries one for its local shells; SDCore uploads one to a host
  when the user lets it.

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
changed rows and decoding it again costs little next to drawing it. *Evidence (M0, 2026-10-23, an M1
Max):* the worst frame short of history — 200 × 60 cells, every row changed, a new colour every 8
characters, 23 KB — took 0.33 ms to build and encode in Go (`frame_bench_test.go`) and 0.41 ms to
decode and apply in Swift, release build (`FrameCostTests`): under 1 ms of the 16 ms between frames.
Because SDCore and the app are built together into one binary, the messages between them are not a
frozen protocol: they change in one commit, both sides at once. Only the keeper protocol is frozen
(02-CONNECTIONS.md §3), because keepers outlive builds.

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
at `engine/` as a Git submodule** (Kennt, 2026-10-29), public under Apache 2.0 since 2026-11-02
(Kennt; planned for the public beta, made public sooner, its whole history checked first for keys,
real addresses and names). *Why:* everything a host runs is then in one repository that can be
read, and the app builds from the exact commit it records, so the published source is the source of
the published keepers. A Go module required by version was weighed and not taken: working on both at
once would have meant a `go.work` pointing at a local checkout, and an app built from uncommitted
engine code would ship keepers no published commit makes. A copy synchronised into a public
repository was not taken either: two places drift.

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
| **Engine** (`engine/`, `client/TerminalKit/`) | `term`, `termhost` with its `Link` interface, `keeper` (the keeper, its protocol, its client, the local link), `shellinteg`, `paneinfo`, `telnet`; the engine's `terminal.proto`; and the keeper program, `host/` (`hostkeeper`, `hostboot`, `procs`, `pages`, `console`, `push` and its wire `pushwire`, 08-PUSH.md §4.5) and `cmd/spectashell-keeper` | `TerminalKit`: the model, the views, the renderer, find, links, fonts, themes, the key row; the engine's generated messages |
| **App** (`core/`, `client/sdTermKit/`, `client/sdTerm/`) | `sshc` (SSH, SFTP, and the SSH links), `sshconfig`, `install`, `keeperssh` (the keeper's commands on a host, over SSH), `files` (the file manager's work on a host), `bus` and `core.proto`, `cmd/sdcore` | `SDCoreBridge`, `Layout`, `Identity`, `Hosts`, `Snippets`, `Triggers`, `Sync`, `Cloud`, `HelpBook`, `Push`, and the app: windows, tabs, settings, the host book, the Notification Service Extension |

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
- **The engine's own name is SpectaShell's** (2026-11-02, before the engine's repository is
  published; it was sdterm, the terminal it was in SiliconDesk). A developer reading their server or
  the engine's source should not meet a name the product does not have, as with the keeper program
  and its folders (AGENTS.md). Its shell integration is `spectashell.bash`, `.zsh` and `.fish`, its
  variables `SPECTASHELL_*`, OSC 133's start option `spectashell_started`, the page commands'
  variable `SPECTASHELL_KEEPER_ID`, and XTVERSION's answer when the app gives no name `spectashell`.
  Two earlier names are still read, since what sends them outlives the change:
  - `sdterm_started`, which SiliconDesk's scripts send on the hosts where it installed them, and
    the engine's own sent until then; a shell keeps the script it started with.
  - `SDTERM_KEEPER_ID`, in shells keepers started from 2026-10-25 to 2026-11-02, so a page command
    in a tmux server started there still finds its shell.
  A host's scripts are beside each build's keeper, a new folder each build, but the Mac app's local
  shells take theirs from the app's own folder, kept from build to build, so the engine's `Install`
  removes what a folder holds that is not one of the scripts: fish reads every file in
  `vendor_conf.d`, and the old `sdterm.fish` beside the new one would have marked each prompt twice.
  One name stays the first one: the prefix of the digest that names a device's page socket, "sdTerm
  pages device", since the app and a host's keeper compute it each from its own build.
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
| Local keeper | Mac only | Yes, and the app quitting or updating | What runs in the shell (02-CONNECTIONS.md §1) |
| SSH shell | Any SSH host | No | Nothing |
| SSH keeper | A host where spectashell-keeper may be put | Yes | What runs in the shell (02-CONNECTIONS.md §3) |

What travels inside the stream — titles, the working directory (OSC 7), shell integration's marks,
notifications, agent status — works on every link alike, because the emulator in SDCore reads it.

The links, and what each part of a connection does, are in two documents of their own,
[02-CONNECTIONS.md](02-CONNECTIONS.md) and [03-FILES.md](03-FILES.md), with their decisions and
evidence:

- **Local shells on the Mac** (02-CONNECTIONS.md §1): every local shell runs in a keeper the app
  carries, so quitting the app, updating it or a crash leaves the shell running, and the next launch
  gives it back with its screen.
- **A plain SSH shell** (02-CONNECTIONS.md §2): the shell any SSH server gives. When the connection
  drops, the pane keeps its last screen and offers Reconnect: nothing on the host kept the shell.
- **The keeper on a host** (02-CONNECTIONS.md §3): where the user allows it, the core puts
  `spectashell-keeper` on the host and every shell there runs in a keeper, which outlives a dropped
  connection, a sleeping device and the app; its protocol is `engine/Docs/KEEPER.md`.
- **The iPad and iPhone in the background** (02-CONNECTIONS.md §4): iOS suspends the app and its
  connections; a shell in a keeper loses nothing, and the core learns at once that a connection
  died rather than waiting for TCP.
- **Port forwarding** (02-CONNECTIONS.md §5): a port of a host opens on the device, over the host's
  SSH connection (`ssh -L`).
- **Telnet and serial ports** (02-CONNECTIONS.md §6): consoles of equipment without SSH — telnet on
  every device, a serial port through the keeper of the machine it is plugged into.
- **Files** (03-FILES.md §1): SFTP lives in the core, and the terminal uses it first, where files
  meet a shell.
- **The file manager** (03-FILES.md §2): a window for a host's files, made from SiliconDesk's
  sdfile, and the SFTP page's two places side by side (03-FILES.md §2.1).

## 6. The app

The look is the platform's (AGENTS.md): what sdterm drew as Motif — its menu bar in the window, the
scroll bar, the find bar, Terminal Options in the Style Manager — becomes the platform's own menu
bar, scroller, find interface and Settings. What sdterm *does* stays: its commands, their keys,
and the rules behind them (sdterm.md §2.3).

The app's parts are in documents of their own, with their decisions and evidence:

- **The screens** (04-APP.md §1): the design handoff and its rounds as built — the sidebar, Hosts
  with Running (a line per machine, a card per shell with its last lines) and the host cards, the
  colours, and the icon.
- **Windows, desks, panes and tabs** (05-WINDOWS.md §1): a window holds desks, a desk panes, a pane
  tabs; the layout is saved at every change.
- **Pages beside a shell** (05-WINDOWS.md §2): a page a shell serves opens in a pane beside it, over
  a forward of its port.
- **Pages an agent uses** (05-WINDOWS.md §3): a coding agent in a kept shell opens and drives those
  pages, through the keeper program's `page` commands and its MCP server.
- **Menus and keys** (04-APP.md §2), **Settings** (04-APP.md §3) and **the iPad and iPhone**
  (04-APP.md §4): the platform's own, with sdterm's commands, keys and options.
- **Attention and notifications** (04-APP.md §5): a pane whose program waits for the user is marked
  until it is looked at, and told in the system's notifications.
- **Coming back** (04-APP.md §6): windows and panes are restored, each pane by its shell's keeper.
- **Syncing through iCloud** (06-SYNC.md §1): the host book, snippets, triggers and trusted host
  keys follow the user through CloudKit; keys and passwords never leave the device.
- **Hosts from elsewhere** (06-SYNC.md §2): hosts imported from an ssh config file and listed from
  DigitalOcean and AWS.
- **Teams** (07-TEAMS.md §1): a group of hosts shared through iCloud, each member with their own
  key, and a shell watched or taken by a teammate.
- **Push** (08-PUSH.md, built 2026-10-30, the relay deployed): a notification to a device that is
  away, sealed on the host by its keeper and sent through Calida Lab's relay (`relay/`) to APNs —
  every host with a keeper to every device of the user's that turned Notify This Device on, by one
  set of rules.
- **Looks** (09-LOOKS.md, designed and built 2026-10-31; what is not built is in 09-LOOKS.md §12):
  the terminal's fonts — bundled, with a fallback by range for Hangul, CJK and the Nerd Fonts'
  icons, box drawing drawn — and colour themes as data, bundled and imported.
- **Help** (04-APP.md §7): the user help in `Docs/help`, shown as SiliconDesk's Help Viewer shows
  its documents.

## 7. What comes from SiliconDesk

Counted 2026-10-23 at SiliconDesk `28a42e2`. *Copy*: taken as it is (names and branding changed).
*Adapt*: taken, with the change named. *Reference*: its rules are kept, the code rewritten because
what it is written against (the widget tree, the session) does not exist here.

### 7.1 Go

| SiliconDesk | Lines (with tests) | sdTerm |
|---|---|---|
| `host/internal/term` | 5,001 | **Copy.** The emulator. Change XTVERSION's `SiliconDesk` and keep `sdterm_started` (the shell scripts' option) |
| `host/internal/termhost` | 819 | **Adapt.** Reads a `Link` (§3.2) instead of `*keeper.Conn`; `TERM_PROGRAM` given by its user, not built in; frames unchanged |
| `host/internal/keeper` protocol, keeper, tests | 937 | **Copy**, then grow: the `Info` frame, the description file beside the socket, directory refresh (02-CONNECTIONS.md §3) |
| `host/internal/keeper/client.go` | 203 | **Adapt.** A connection over any stream (an SSH channel), not only a Unix socket |
| `host/internal/shellinteg` and its scripts | 768 | **Copy.** Paths become `sdterm`'s |
| `host/internal/paneinfo` | 642 | **Copy** for Linux hosts, into the keeper; a Mac reader is new (02-CONNECTIONS.md §1) |
| `host/internal/ports` | 449 | **Copy**, into the keeper (Linux) |
| `host/internal/sshconfig` | 366 | **Copy.** The Mac's host book |
| `host/internal/paths` `EnsurePrivateDir` | ~30 | **Copy**, into the keeper: the socket folder must be the user's own (02-CONNECTIONS.md §3) |
| `host/internal/session/terminal.go` pacing | ~40 | **Adapt** into SDCore (§3.1) |
| `apps/terminal/restart.go` resume, `termpaths.go` path reading | ~150 | **Adapt.** Claude Code's resume command, printed paths |
| `apps/terminal/layout.go`, `attention.go`, `hosts.go`, `snippets.go`, `triggers.go`, `settings.go` | 1,693 | **Reference.** Rules for the app in Swift — layout (05-WINDOWS.md §1), attention (04-APP.md §5), hosts, snippets and triggers (06-SYNC.md §1), settings (04-APP.md §3); `hosts.go`'s scripts copied |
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
| `KnownHosts` | 81 | **Reference.** Its rules move to SDCore (02-CONNECTIONS.md §2), the file format kept |
| `SessionInstaller` | 239 | **Reference.** Its install steps, rewritten in Go for the keeper (02-CONNECTIONS.md §3) |
| `HostBook` | 174 | **Adapt.** Gains the login and jump fields |
| `ConnectView`'s fingerprint text, `HostKeySheet`, `PasswordSheet` | — | **Adapt** to native sheets |
| `SSHConnection`, `Tunnel`, `BrowserProxy`, `SSHTransport` | 1,284 | Not taken: SSH is SDCore's (§3.1) |
| `KeyboardFocus`, `DeskCursorHold`, `StyleManager` (except its Terminal section) | — | Not taken |
| For M7: `NativeCollection`, `NativeCollectionUIKit`, `HostQuickLook`, `DragAndDrop` | 2,451 | **Adapt** for the file manager (03-FILES.md §2); `apps/sdfile` and `folders.py` are **Reference** |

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
├── AGENTS.md, CLAUDE.md, README.md
├── Docs/
│   ├── design/                this design, numbered in reading order: 01-DESIGN.md (the whole in
│   │                          brief), 02-CONNECTIONS.md, 03-FILES.md, 04-APP.md, 05-WINDOWS.md,
│   │                          06-SYNC.md, 07-TEAMS.md, 08-PUSH.md, 09-LOOKS.md
│   ├── USERS.md, TEAM-ACCOUNTS.md
│   └── help/                  the user help, bundled with the app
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
│   │                          console, push and pushwire (08-PUSH.md §4.5)
│   ├── cmd/spectashell-keeper      the keeper program
│   ├── Docs/KEEPER.md         the keeper protocol
│   └── scripts/               build-keeper.sh
├── core/                      THE APP LAYER — Go module github.com/kennss/spectashell/core
│   ├── proto/core.proto       connecting, questions, the host book (imports terminal.proto)
│   ├── internal/sshc          SSH: login, host keys, jumps, shells, exec, SFTP; the SSH links
│   ├── internal/sshconfig     ~/.ssh/config
│   ├── internal/install       putting spectashell-keeper on a host
│   ├── internal/keeperssh     running spectashell-keeper's commands on a host over SSH
│   ├── internal/files         the file manager's work on a host: copies, archives (03-FILES.md §2)
│   ├── internal/bus           the messages to and from the app
│   ├── internal/sshtest       an SSH server in the test process, for the tests
│   └── cmd/sdcore             the C archive's exports
├── client/
│   ├── TerminalKit/           THE ENGINE'S SWIFT PACKAGE — model, views, renderer, find, links,
│   │                          fonts, themes, key row, the generated messages
│   ├── sdTermKit/             the app layer's package: SDCoreBridge, Layout, Identity, Hosts,
│   │                          Snippets, Triggers, Sync, Cloud, HelpBook, Push
│   ├── sdTerm/                the app: Mac and iOS targets, and the Notification Service
│   │                          Extension (Notifications, built for each; 08-PUSH.md §6)
│   ├── sdTermTests/, sdTermUITests/  the Mac app's tests; the walkthroughs on devices
│   └── project.yml            XcodeGen; the Xcode project is generated, never committed
├── relay/                     THE PUSH RELAY — Go module of its own, a container on Calida Lab's
│                              droplet (08-PUSH.md §7); deploy/ holds its compose and nginx files
├── buf.yaml                   the protobuf workspace: the engine's module and the app layer's
└── scripts/                   build-core.sh (the xcframework), check.sh, check-licences.py,
                               check-doc-refs.py (references to these documents' sections),
                               gen-swift.sh, protoc-gen-swift.sh, take-from-silicondesk.py,
                               build-manual.py (the website's manual, 04-APP.md §7), and the
                               generators named in AGENTS.md: make-app-icons.swift,
                               make-host-icons.py, make-device-names.py, fetch-fonts.py,
                               make-symbols-font.py, make-themes.py, make-notices.py
```

The engine is a Go module and a Swift package of its own, with their own `go.mod` and
`Package.swift`, not a set of directories inside the app's: a module cannot import what it does not
require, so the direction of §3.2 holds by construction. The Go module is a repository of its own
(§3.2); the app layer requires it by the submodule's path (`replace … => ../engine`).

- **Builds.** `scripts/build-core.sh` builds `SDCore.xcframework` (§4.1);
  `engine/scripts/build-keeper.sh` builds `spectashell-keeper` for Linux x86_64 and aarch64 (static,
  no cgo) and the Mac (arm64 and x86_64), with their checksums (§3.2). The Mac's is an app bundle,
  SpectaShell Keeper, signed by Calida Lab's Developer ID in every build of both apps
  (`scripts/build-keepers.sh`), so macOS keeps one privacy grant for it (02-CONNECTIONS.md §1). The
  Mac app carries the Mac keeper for its own shells and all four for hosts, gzipped (the Macs' as
  bundles in tars); the iOS app carries the four.
- **Generated files** are committed, as in SiliconDesk: the protobuf code for Go and Swift from
  `proto/` (buf). The xcframework and the Xcode project are not.
- **Tests.** `go vet ./... && go test -race ./...` in `engine/`, `core/` and `relay/`;
  `xcrun swift test` in `client/TerminalKit` and `client/sdTermKit`; the Mac app's tests through
  `xcodebuild` (AGENTS.md). `scripts/check.sh` runs the Go side, the licence and document-reference
  checks and the manual's build; `--client` adds the Swift side. There is no CI: the checks are run
  by hand.
- **The model and views are one Swift module** (`TerminalKit`), so SiliconDesk's `internal` types —
  `TerminalViewCore`, `TerminalTheme`, `TerminalFind` — stay internal; what the app needs (a pane
  view, the model, settings) is made public deliberately, as the engine's interface.
- **Identifiers.** The bundle id is `ai.calidalab.sdterm`, after SiliconDesk's
  `ai.calidalab.silicondesk`.

### 8.1 Licences

**sdTerm's own code is published under the GNU GPL, version 3; the engine stays under Apache 2.0**
(Kennt, 2026-12-13). Open source is how a terminal that holds people's SSH keys earns their trust,
and how SiliconScope was found. The GPL keeps a copy from going out closed, and on the App Store
only the copyright holder can ship GPL code, so a rebuilt copy cannot be sold there. That holds only
while every line of the app is Calida Lab's: a pull request is read as a proposal and the change is
written here anew, its author credited (CONTRIBUTING.md), as SiliconScope does. The engine and the
keeper take pull requests as they come: a contribution comes in under Apache 2.0 (its section 5),
which lets it into the GPL app and onto the App Store alike. No App Store exception is added to the
GPL: it would let a copy onto the store too. *Turned down:* a CLA, which keeps contributors away and
buys a right the rewriting makes needless; the Functional Source License (no competing use for two
years), which is not an open-source licence and would be argued over; MIT or Apache 2.0 for the app,
under which a copy could be sold.

**Only permissive licences, so sdTerm can be sold** (Kennt, 2026-10-23; the engine is no longer sold
on its own, §3.2). A GPL or AGPL library anywhere in the app would bind the whole of it to that
licence, and one slips in easily — SnowChat's client is AGPL. Published under the GPL itself since
2026-12-13, the app is still sold on the App Store, which needs every author's leave: a GPL library
of someone else's would need theirs.

- **Allowed:** MIT, BSD (2- and 3-clause), Apache 2.0, ISC, zlib, and public domain. Fonts under the
  SIL Open Font License 1.1, which binds only the font itself: it may ship inside a paid app, whole
  and unmodified, and may not be sold on its own.
- **Not allowed:** GPL, LGPL and AGPL of any version, SSPL, the Commons Clause and other
  no-selling terms, and anything without a licence. Anything else (MPL, EPL, CC-BY-SA) only with
  Kennt's yes, written down here.
- **Checked at every build, not once.** `scripts/check-licences.py` reads every Go module the
  modules require (`go list -m all`, each module's licence file) and every pin in the Swift
  packages' `Package.resolved`, and fails on one that is not on the allowed list or not known to
  it; `scripts/check.sh` runs it. Adding a dependency means adding its licence to the list, in
  the same commit. Since 2026-10-31 it also reads what TerminalKit bundles — every font, glyph set
  and theme has an entry in `Resources/Licences/manifest.json` with its licence file, and a font's
  bytes are its release's (09-LOOKS.md §8) — and holds that `Libraries.json`, the libraries the
  Licences screen shows (`scripts/make-notices.py`), lists the libraries linked now.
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
| `go.etcd.io/bbolt`, the push relay's store (`relay/`, 08-PUSH.md §7.1) | MIT |
| `github.com/pkg/sftp` and its `github.com/kr/fs` | BSD-2-Clause, BSD-3-Clause |
| `github.com/BurntSushi/toml` (only if sdterm's TOML files are imported) | MIT |
| `apple/swift-protobuf` | Apache 2.0 |
| `swiftlang/swift-markdown` (Help's Markdown, 04-APP.md §7) | Apache 2.0 |
| `swiftlang/swift-cmark`, swift-markdown's parser | BSD-2-Clause and MIT, both in its COPYING; the CommonMark spec in its tests, not built into the app, is CC-BY-SA 4.0 |
| Sparkle 2 (Mac updates) | MIT; inside it bsdiff (BSD-2-Clause), sais-lite (MIT), orlp/ed25519 (zlib) |
| D2Coding | SIL OFL 1.1 (font) |
| JetBrains Mono 2.304 | SIL OFL 1.1 (font) |
| Fira Code 6.2 | SIL OFL 1.1 (font) |
| Cascadia Code 2407.24 | SIL OFL 1.1, reserved name "Cascadia Code" (font) |
| UDEV Gothic 2.2.0 | SIL OFL 1.1, reserved name "UDEV Gothic" (font) |
| VT323 2.000 | SIL OFL 1.1 (font) |
| SpectaShell Symbols (Nerd Fonts 3.5.1 without Codicons; Font Awesome Free 6.5.1 and 7.3.1; 09-LOOKS.md §3.7) | SIL OFL 1.1 as a whole; its glyph sets MIT, Apache 2.0 (Material Design Icons), OFL 1.1 (Font Awesome, Pomicons, Weather Icons) and The Unlicense (Font Logos) |
| Solarized, Dracula, Catppuccin, Nord, Rosé Pine, Kanagawa, Everforest, Night Owl, Tomorrow (colour themes, 09-LOOKS.md §4.2) | MIT |
| One Dark (joshdick/onedark.vim; from Atom's, GitHub Inc.) | MIT |
| Ayu (vscode-ayu; colours ayu-colors, Konstantin Pschera) | MIT |
| GitHub Theme (projekt0n; from Primer's) | MIT |
| Gruvbox (Pavel Pertsev) | MIT, declared in its README |
| Tokyo Night (folke/tokyonight.nvim; from Enkia's, MIT) | Apache 2.0, the files changed (converted) |
| Simple Icons 13.21.0, the systems' logos (`client/Icon/OS/`, 2026-10-25) and the clouds' (`client/Icon/Providers/`) | CC0 1.0 (public domain); the marks drawn stay their owners' trademarks |
| The AWS signing test suite's cases (`awslabs/aws-c-auth`, in sdTermKit's CloudTests only, not shipped) | Apache 2.0 |
| SiliconDesk's code taken (§7) | Kennt's own: all 72 commits touching it are his, with no co-author or sign-off trailers from anyone else, so he may license it as he likes; its shell scripts follow kitty's injection technique, in code of their own |

### 8.2 Distribution

- **The Mac app is notarized and updates itself with Sparkle 2** (Kennt, 2026-10-23; built
  2026-11-02), as SiliconScope does: an EdDSA-signed appcast, its `SUFeedURL` and `SUPublicEDKey` in
  Info.plist. The appcast is served from calidalab.ai
  (`https://www.calidalab.ai/spectashell/appcast.xml`, behind Cloudflare like the other sites), so
  the copies installed never change feeds. The key is SpectaShell's own, not SiliconScope's —
  Sparkle's keychain account `spectashell` on the releasing Mac — so one app's key signs no other's
  updates; losing it would leave the installed copies with no update they accept, so it must be
  exported and kept apart (`generate_keys --account spectashell -x`). The updater runs in Release
  builds only (`Updater.swift`): a Debug build installed from Xcode would otherwise be replaced by
  the release of its version. The CloudKit entitlement needs a Developer ID provisioning profile in
  the app (06-SYNC.md §1).
- **The disk images are the repository's GitHub releases** (Kennt, 2026-12-16), each tagged
  `v<version>-<build>` at the commit it was built from, with its DMG twice: under its own name,
  which the appcast's update points at, and as `SpectaShell.dmg`, which every Download for Mac
  button on the site reaches through `releases/latest/download/SpectaShell.dmg`, so no page changes
  with a release. A public repository showing no release reads as abandoned to the developers who
  land on it, and a release counts its downloads and tells its watchers, where the site's own copies
  were counted only by reading Cloudflare's logs. Until then, while the repository was private, the
  DMGs were on calidalab.ai (`/spectashell/download/SpectaShell-<version>-<build>.dmg` from 0.9.0
  (2), and `SpectaShell.dmg` a link to the newest); build 13's appcast still points there, and the
  web server sends the old `SpectaShell.dmg` to the newest release, for the links to it already
  out. The order of a release: `scripts/release-mac.sh` builds it and writes the appcast for its
  release, `scripts/publish-mac.sh` makes the release and checks both downloads give the DMG's
  bytes, and only then the appcast goes to the site, so it never offers a download not there yet.
  `release-mac.sh` does not publish because the website's demo is built with it too
  (`scripts/site-media/shoot.sh desk`).
- **One script makes the Mac release, and checks it before Apple does** (`scripts/release-mac.sh`,
  2026-11-01). It archives the Release build, exports it with Developer ID against production iCloud
  and push, checks every signature (Developer ID, hardened runtime, a secure timestamp) — the
  keepers the app puts on other Macs too, unpacked from their tars — and both production
  entitlements, then notarizes and staples the app and a signed DMG of it. The keepers for Mac hosts
  must be so signed because the notary opens what the bundle carries: the first submission was
  refused while they were signed ad hoc, and the second, with them signed, was accepted. The script
  signed them after the export until 2026-11-07; the build signs them since.
- **The iPad and iPhone app** goes through TestFlight, then the App Store. `scripts/release-ios.sh`
  (2026-11-02) archives the Release build, exports it for the App Store against production iCloud
  and push, checks the Apple Distribution signatures, both production entitlements, that the keepers
  inside are of the app's own build and that those for Macs are signed with Developer ID, then
  uploads it with the Apple ID signed in to Xcode (`SKIP_UPLOAD=1` stops before). The build number
  is never changed by the export: the keepers' build id is made from it at build time, so each
  upload of a version raises it in `project.yml`.
- **The iOS app and its Notification Service Extension each carry a privacy manifest**
  (`PrivacyInfo.xcprivacy`, 2026-11-01), declared from the binaries' symbols, not from memory. The
  app: UserDefaults for its own settings (CA92.1); file timestamps (C617.1), from the core's `stat`,
  `fstat`, `fstatat` and `lstat` on the app's own files and `attributesOfItem` in `PrintedPaths`;
  system boot time (35F9.1), from the core's `mach_absolute_time`, which Go's clock measures
  intervals with. It collects one datum, the device's APNs token sent to the push relay
  (08-PUSH.md), declared as a device ID for the app's functionality, not linked to the user and
  not used for tracking. The extension links `PushDevice`, so it declares UserDefaults too, and
  collects nothing itself. The Mac app is not distributed through the App Store and has none; its
  extension, built from the same folder, carries the extension's.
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
  a 2.0.
- **The trial** is App Store guideline 3.1.1's form for apps without subscriptions: a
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
| **M1** | The Mac terminal: tabs, splits, menus and keys, Settings, find, links, drops, paste history, scroll bar, shell integration, attention and notifications, coming back after a restart | Kennt works in it in place of sdterm for a day; `ssh` to the NAS on the LAN works from a local shell, and still after an update (02-CONNECTIONS.md §2) |
| **M2** | SSH in SDCore: host book (with `~/.ssh/config`), login chain, host keys, jumps, plain shells | The GPU box, the NAS and a host with an RSA key and a one-time code all open from the Mac |
| **M3** | Keepers on hosts: install, start, attach, list, take-over, `Info`, shell integration, Claude Code's resume after a reboot | A Claude Code session on the box survives Wi-Fi off and on, the Mac sleeping, and the app being replaced by a new build |
| **M4** | The iPad: scenes, tab strip, splits, key row, hardware keyboard, device key with Face ID, background and return; iCloud sync (06-SYNC.md §1) | On the iPad Pro (2nd generation; Kennt, 2026-10-23: sdTerm is tested there, the iPad Pro M5 runs SiliconDesk's UI tests), the box's keeper opened from the Mac carries on, and a host added on the Mac is there; a keeper's pane is back within 3 seconds of returning to the app (02-CONNECTIONS.md §4) |
| **M5** | The iPhone: one pane at a time, the switcher, the scrolling key row, find, text size | Claude Code is usable on an iPhone held upright |
| **M6** | Distribution: the Mac's notarized build and its updates (§8.2); TestFlight for iOS; the purchase and the trial (§8.3) | When Kennt calls it |
| **M7** | The file manager for hosts, from sdfile (03-FILES.md §2) | Kennt sorts ComfyUI's outputs on the box from the iPad, and drags one to Photos |

## 10. Open questions

For Kennt. Settled on 2026-10-23: SSH in Go (§3.1), syncing through iCloud (06-SYNC.md §1), the
system's tabs on the Mac (05-WINDOWS.md §1), Sparkle (§8.2), the engine's independence (§3.2) and
permissive licences only (§8.1); SFTP in the terminal first and a file manager from sdfile in M7
(03-FILES.md §1, 03-FILES.md §2); the Mac free and iOS $24 per major version after a 14-day trial
(§8.3).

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
4. **Teams** (07-TEAMS.md §1). Joining a shell to watch and taking its keyboard, and a group shared
   with a team by invitation, with its roles, and its members' keys let in host by host, are built
   (2026-10-26); a team's snippets come next. Open until a team asks: whether members on accounts of
   their own must join each other's shells, which needs keepers that let other users in.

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

[sdterm2]: ../../../SiliconDesk/Docs/SDTERM-2.md
[sdfile]: ../../../SiliconDesk/Docs/apps/sdfile.md
