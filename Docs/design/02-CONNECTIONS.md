# Connections — how SpectaShell reaches a shell

> Author: Kennt Kim · Created: 2026-10-30 · Last updated: 2026-12-13
>
> Part of SpectaShell's design, [01-DESIGN.md](01-DESIGN.md) §5, moved out of it on 2026-10-30 as
> it was; each decision keeps its date. Sections of other documents are named with them
> (`01-DESIGN.md §3.2`); a bare `§2` is this document's.

## 1. Local shells on the Mac

Every local shell runs in a keeper, as every shell does in SiliconDesk: the app carries
`spectashell-keeper` (built for the Mac as an app bundle, SpectaShell Keeper, below) and starts one
per shell with SiliconDesk's handshake (`keeper.Start`: a JSON configuration on standard input,
`ready` on standard output, a session of its own). So quitting the app, updating it or a crash
leaves every shell running, and the next launch gives each back with its screen, as SiliconDesk's
sessions do; after a restart of the Mac, which no shell survives, the app asks and reopens
(sdterm.md §2.3), with the Mac's boot time (`kern.boottime`) in place of Linux's `boot_id`.

- **The keeper the app carries is replaced by a rename, never written over.** *Bug fixed
  (2026-10-23):* two shells ended when a rebuild copied a new `spectashell-keeper` over the old file
  in place; the system killed their keepers at their next page-in ("SIGKILL (Code Signature
  Invalid)", an invalid page, in both crash reports, at the minute of each build). The build now
  copies and signs it under a temporary name and renames it into place, so running keepers keep
  their own file. *Evidence:* with a keeper running, a reinstall gave the file a new inode while the
  keeper still ran the old one. An update that replaces the whole app (Sparkle, 01-DESIGN.md §8.2)
  is another matter: it deletes the old app, which the next entry is about.
- **A local shell's keeper runs a copy of the app's keeper program, never the app's own.** *Bug
  fixed (2026-11-26):* two shells kept since 2026-11-12 refused `~/Desktop` to everything in them, a
  new `claude` too ("Operation not permitted"), until their tabs were closed. Their keepers ran the
  program from the app bundle of build 4, which had been moved to the Trash, and the Trash had been
  emptied: the keeper ran on from its unlinked file (`lsof +L1`: no link left), but macOS could no
  longer read its identity (`proc_pidpath` failed for it), and its shells, which answer to it (the
  next entry), were refused the protected folders. An update does the same to every kept shell:
  Sparkle 2.9.3 swaps the new app in (`renamex_np`, `RENAME_SWAP`) and removes the old one as it
  relaunches the app (`SUPlainInstaller` `performCleanup`), not to the Trash. So the core copies the
  program, as `Contents/Helpers` holds it (the bundle beside the link to its executable), into
  `~/Library/Application Support/sdTerm/keeper-programs/<build>/` (`Start.keeper_programs`,
  `core/internal/keeperprogram`) once per build — made in a hidden folder and renamed into place, so
  a build's folder is whole whenever it exists — and starts each local keeper, and a console in its
  shell, from there. At each start it removes the other builds' folders that no process of the user
  runs a program from; a shared lock from the copy to the keeper's start, and an exclusive one for
  the removal, keep two apps sharing the folder (a release and a debug build) from removing a build
  the other is about to start. The copy is judged as SpectaShell Keeper, as the app's was: macOS
  keeps the grant by the bundle id, at any path (the next entry). Not `~/.local/share/spectashell`,
  the installer's, whose keepers are those SSH connections to this Mac started (`bus/keepers.go`).
  *Evidence:* a keeper started from a copy of the bundle at another path read `~/Desktop`; with that
  copy deleted under it, its shell still read for 12 minutes, then was refused at every try, while a
  keeper started from an intact copy read on beside it — so the refusal comes some time after the
  deletion, not with it; the core's test `TestALocalShellsKeeperRunsItsBuildsCopyOfTheProgram` fails
  without the copy (the keeper ran the program the app gave), and `keeperprogram`'s tests check that
  the copy runs once the source is deleted, keeps its signature, is made once, and that only builds
  nothing runs are removed. *What it costs:* a copy, about 28 MB, for each build still running.
  Shells kept before the change still run the app's program, and lose the folders after the first
  update that follows, once. *Turned down:* the keeper starting the new build's program in its own
  place (exec, keeping the terminal's descriptor), which must hand over the kept output and the
  connections, for the same result.
- **A keeper on a Mac answers for itself to macOS's privacy checks, as SpectaShell Keeper.** *Bug
  fixed (2026-11-07):* shells kept on the Mac reached over SSH from itself lost `~/Desktop` once the
  app relaunched — `ls ~/Desktop` said "Operation not permitted" while `~/Documents` still read.
  macOS (TCC) judges a file access by the process responsible for it, and a keeper started by
  `spectashell-keeper start` over SSH answered to that SSH login's `sshd-session`; once the
  connection ended, tccd judged by a process that was gone and refused ("Platform binary prompting
  is 'Deny' because: is Platform Binary"), for the rest of the shell's life. A keeper outlives the
  connection that started it by design, so it now starts responsible for itself (`posix_spawn` with
  `responsibility_spawnattrs_setdisclaim`, as iTerm2 and VS Code start their shells;
  `keeper/spawn_darwin.go`), whether the app or SSH starts it, and macOS asks once, for "SpectaShell
  Keeper", whose answer serves every keeper after. For that the keeper is an app bundle,
  `spectashell-keeper.app` (id `ai.calidalab.sdterm.keeper`), signed by Calida Lab's Developer ID in
  every build of both apps (`scripts/build-keepers.sh`); `spectashell-keeper` beside it, in the Mac
  app's `Contents/Helpers` and in a host's build folder (§3), is a link to its executable, so every
  path that named the program still does. *Evidence,* each with a small probe that reads
  `~/Desktop`, run over SSH to this Mac: a plain child of the probe was refused; a child started
  disclaimed made macOS ask under the probe's own name, and read once allowed; a lone binary signed
  with the Developer ID was asked about again at another path (tccd recorded it by
  `identifier_type=Path`); a bundle so signed was asked about once (`identifier_type=Bundle ID`),
  and a second build of it at another path, and the same run through a link, read without asking.
  The engine's test `TestSpawnedKeeperAnswersForItself` fails without the disclaim: the child
  answers to the test's `sshd-session`. *What it costs:* a Mac reached only over SSH, with no one at
  its screen, asks there the first time a kept shell opens a protected folder, and the shell waits
  for the answer; granting SpectaShell Keeper the folders, or Full Disk Access, in System Settings ›
  Privacy & Security answers it ahead (the help's security page). Before, such a shell read the
  folder only while its SSH connection lived. *Turned down:* keeping the keeper a lone binary, which
  macOS records by path, so each build's new folder would ask again.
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
  folder, which macOS cleans (§3 has the evidence). A Unix socket's path may be at most 104 bytes
  on macOS: keeper ids are 16 characters, and a home folder too long for them is an error the app
  shows, never a silent failure. It is the same folder a keeper uses when this Mac is reached as a
  host (§3), so a shell started here can be taken over from the iPhone over SSH to this Mac.
- **A shell to follow from the iPad is opened on the Mac as a local shell, not over SSH to the Mac
  itself** (2026-11-11). A local shell's keeper is started by the app, in the user's graphical
  login session (Aqua), and its shell can use the login keychain; a keeper started over SSH is in
  that login's session (Background), as every SSH login on a Mac is, and the keychain refuses it
  ("User interaction is not allowed"), so `codesign` with the Developer ID fails with
  errSecInternalComponent, and so do `gh`, notarytool's keychain profiles and whatever else reads
  the keychain, until `security unlock-keychain` in that shell. The iPad lists a local shell under
  the Mac's host all the same: `spectashell-keeper list` reads the whole folder, the app's keepers
  too. *Evidence:* Kennt kept his Mac's shells over SSH from the Mac app to the Mac itself, so the
  iPad could follow them; in one, `launchctl managername` said `Background` and a SiliconScope
  release could not sign until the keychain was unlocked; in a local tab the same checks said `Aqua`
  and the keychain opened, and the iPad attached to it. Nothing in the app changed: the help's
  keepers page says which to open.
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
  on (SiliconDesk PROTOCOL.md §7.8) — the keeper reads and reports (§3). SiliconDesk reads it from
  Linux's `/proc`; the Mac needs a `libproc` and `sysctl` reader of the same shape, which is new
  code.

## 2. A plain SSH shell

The shell any SSH server gives: a session channel with a pseudo-terminal (`xterm-256color`, the
pane's size), `LANG`, `COLORTERM` and `TERM_PROGRAM` offered as environment (servers may refuse
them), then the shell. Resizing sends `window-change`; the exit status ends the pane as a local
shell's does. When the connection drops, the pane keeps its last screen with a line saying so and a
Reconnect, which opens a new shell: nothing on the host kept the old one.

- **Hosts.** The host book is the app's own (`hosts.json`, synced, 06-SYNC.md §1), on every device.
  On the Mac, `~/.ssh/config` is read by SiliconDesk's `sshconfig` (Include, `%h`, first value wins)
  and its hosts shown apart on the Hosts page, "read from the file, never written · not synced";
  Import from SSH Config… copies them into the book (06-SYNC.md §2), and a book host whose address
  is an alias of the file takes the file's settings for it. *Changed from the first plan* (hosts
  added in the app joining the file): the book syncs to devices that have no such file, and the app
  never writes the user's.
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
  machine id is read only after the login, too late for the question (04-APP.md §1, the machine id).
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
  a keeper's shell outlives every connection (§3), so a variable set as it started would name a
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
  install it in the host's startup files: a shell on a host has it when it runs in a keeper (§3),
  which injects it as a local shell's is. *Not built:* sdterm's Install Shell Integration, which
  adds a line to the user's startup file — the app edits no shell file (01-DESIGN.md §2, principle
  7).
- **The terminals on one host share its connection** (`sshc.Pool`, M2, 2026-10-23). A split or a
  new tab from a pane on a host opens another shell on that host, over the same connection, so a
  second pane asks for no password or code; panes that open while the connection is still being
  made wait for its one login. The connection ends with its last terminal, and one that died is
  dropped at once, so the next pane connects anew.
- **Questions are messages** (01-DESIGN.md §4.2): a host key, a password, a passphrase, a host's
  prompt and putting the device key on a host are `Question`s the app shows as sheets on the pane's
  window; closing the pane withdraws them. A key file's passphrase and the device key's Face ID are
  asked only for a key the host takes: x/crypto asks the host before it signs.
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
  Panes on hosts come back with keepers (§3, M3).
- *Found on real hosts (2026-10-23):* x/crypto's `knownhosts` check takes `host:port` and itself
  finds a port-22 host's line by its bare name; given the bare name, every host on port 22 failed
  with "missing port in address". The test server listens on other ports, so only the real NAS and
  GPU box showed it; `TestAHostOnPort22IsFoundUnderItsName` now covers it. Both hosts' sshd refused
  `TERM_PROGRAM` (`AcceptEnv` is `LANG LC_*` by default), as expected; `LANG` and the size arrived.

## 3. The keeper on a host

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
| `spectashell-keeper page <command>` | *(2026-10-25)* An agent's command to the page beside its shell (05-WINDOWS.md §3) |
| `spectashell-keeper mcp` | *(2026-10-25)* The same commands as an MCP server on standard input and output (05-WINDOWS.md §3) |
| `spectashell-keeper pages-relay <device>` | *(2026-10-25)* Run by the core over an exec channel: passes the device's page commands between its socket on the host and the channel (05-WINDOWS.md §3) |
| `spectashell-keeper builds` | *(2026-10-26)* Prints the builds in use there — of its keepers, and of every program of the user's running from the installer's folder — whose folders the next install keeps |

- **Install**, as SiliconDesk's `SessionInstaller` installs its session: `uname` to learn the
  system and machine (Linux x86_64 and aarch64, macOS arm64 and x86_64), the binary gzipped over an
  exec channel's standard input into `~/.local/share/spectashell/<build>/`, a temporary name renamed
  into place, `version` checked, then a `.complete` marker. Every command is wrapped in `sh -c`, so
  the user's shell does not matter. A Mac is sent the app bundle, `spectashell-keeper.app`, in a
  gzipped tar, unpacked beside the link `spectashell-keeper` to its executable (2026-11-07, §1);
  the keeper writes its shell integration scripts beside the bundle, never inside it, which would
  break its signature (`hostkeeper.ProgramDir`).
  - *The binary is compared before it is kept* (2026-10-29): its SHA-256 on the host (`sha256sum`,
    else `shasum`) must be the app's binary's (a Mac's: the tar's as sent), or it is removed unrun
    and the install fails (`TestAKeeperThatArrivesDamagedIsNotKept`). A host with neither tool is
    not refused; the keeper's `version` is then the only check. It guards the transfer, not the
    account: whoever can write to `~/.local/share` is that user already.
- **Sockets depend on the host's system.**
  - *Linux:* `/tmp/spectashell-<uid>/keepers/`, tmux's place and SiliconDesk's — not
    `$XDG_RUNTIME_DIR`, which logind deletes when the user's last login ends unless lingering is on
    (off by default on Ubuntu), taking the sockets of shells that must outlive every login
    (SiliconDesk `paths.go`). Each keeper refreshes the times of its socket, its description and
    the directory, so `systemd-tmpfiles` never ages them out; in SiliconDesk the session did that,
    and here there is no session.
  - *macOS:* `~/Library/Application Support/SpectaShell/keepers/`, the folder the Mac app uses for
    its own (§1). *Evidence (2026-10-23, macOS 27):* `/usr/libexec/tmp_cleaner` runs daily and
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
  than use it, and `SPECTASHELL_RUNTIME_DIR` names another place. The `keepers` folder inside is checked
  the same way, and descriptions are written 0600.
- **`list` never connects to a keeper**, because connecting takes it over (sdterm.md §2.2, the
  gotcha found in SiliconDesk's tests). Each keeper writes its description — id, program, title,
  directory, started, exited, the build that started it — beside its socket, and `list` reads those.
- **One device at a time.** Attaching takes a keeper over from whoever held it, as in SiliconDesk:
  opening the Mac's tab on the iPad moves the shell to the iPad, and the Mac's pane says that
  another device took it, with a button to take it back. *(2026-10-26.)* Another device may join
  instead, to watch without taking it, and take the keyboard when it wants it (07-TEAMS.md §1).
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
  with the layout, and the app asks and reopens as on the Mac (§1), with Claude Code's resume
  command typed at the first prompt (sdterm.md §2.3).
- **Where it stops**: logind with `KillUserProcesses=yes` ends every process of a user whose last
  login ends, keepers included, as it ends tmux. The app cannot tell that from any other kill: a
  pane whose keeper is found gone, with no restart and no word left, says "Its keeper stopped
  without a word: it was killed, or <host> shut down" (`PaneLines.ended`), and the user help's
  troubleshooting names `KillUserProcesses` among the causes.
- **Asked once per host** (M3, 2026-10-23). The first connection to a host asks whether to keep
  its shells running there, saying what is put where; the answer is kept per host
  (`[user@]host[:port]`, in the host book) and changed from the host's menu in New Connection.
  The app carries the four host keepers gzipped (Linux and macOS, x86_64 and arm64, the Macs' as
  bundles in tars; 3.5–8.3 MB each) in `Contents/Resources/keepers`.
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
account of a team's host someone else shares (07-TEAMS.md §1) — as
`restrict,command="$HOME/.local/share/spectashell/current/spectashell-keeper list"`: OpenSSH runs
that command whatever the key asks, and gives it no terminal, forwarding or files. A quiet listing
with no connection to the host logs in with that key alone; a host that turns it down is not tried
again in the run until the key is put there, since a login refused every half minute is what
fail2ban bans an address for. `current` is the link the installer keeps to the build last put to
use, and the keeper program's listing carries the login's home. *Evidence:* two iPads and a Mac
listed 5, 7 and 7 shells (2026-10-25): the device key asks Face ID at every signature (01-DESIGN.md
§4.3), so a device listed only hosts it had a connection to. Termius, Prompt and the rest ask Face
ID at every login with a Secure Enclave key and show only the device's own sessions;
LocalAuthentication's reuse window is not sure to cover a Secure Enclave key's signature. *Turned
down:* one Face ID at launch kept for listings (a connection dropped on sleep asks again), and the
devices sharing what they listed through iCloud (the shells' last lines would leave the device).
Someone with the device unlocked can read the shells' names and last lines with the key, which the
app shows them anyway.

**Every device's listing key goes on a host whenever any of them logs in there with a key** (Kennt,
2026-10-25). The listing keys' public halves sync through iCloud in each device's record (`Device`,
06-SYNC.md §1), and a login with the device key or one of the user's own (`~/.ssh/id_ed25519`,
`id_rsa`) puts every approved device's (06-SYNC.md §1) on the host that is not there yet, each
restricted as above; keys that arrive while such a login is open go on over it at once, since iCloud
brings them to the Mac minutes after launch and its connections outlive that (calidalab,
2026-10-25). So a shell started on the Mac is listed on the iPad, which has never logged in there
with a key of its own. A device's own key, removed on another, is put back: the device is still
there. A device not approved yet, or taken off the user's hosts, gets its listing key put on by no
other device (06-SYNC.md §1). *Evidence:* the M5 iPad listed no shell on the NAS (2026-10-25): its
device key was not on the NAS, so neither was its listing key, and every other device logged in
there with keys the iPad does not have. *Turned down:* listing keys put on only by the device that
made them, which leaves a device without a key login to a host unable to list it. A listing key is
found on a host by its key, not its line's second field (`sshc/installkey.go`): every listing line
starts with the same options, so the second device's key was taken for the first's and never put on.

## 4. The iPad and iPhone in the background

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
not done before that is measured on the iPad. The app's own notifications from a program (a
waiting agent, a long command's end) reach the user only while it still runs; a suspended iPhone
is reached by push (08-PUSH.md, built 2026-10-30): a shell's keeper seals the notification and
sends it through Calida Lab's relay to APNs, once every device of the user's is away. A plain SSH
shell has no keeper, so nothing is pushed from it.

**A pane whose login needs Face ID connects again when the app comes to the front, not on its
timer.** iOS shows Face ID and the device's password only over an app in front; in the background
LocalAuthentication refuses (`LAError.notInteractive`, "Caller is not running foreground") after
about five seconds, with nothing shown. On 2026-11-27 an iPhone locked with a keeper's pane open on
the Mac was woken by a network change: its connection was found dead, the pane connected again by
itself, the Mac took the device key, and the signature failed, at every attempt of the timer, each
logged as "the login was cancelled". So the app answers such a signature `not_in_front` — at once
in the background, or when LocalAuthentication refuses so — the login stops there as for a check
turned down, and the pane waits for the app's next check while in front (`SetFront`, then
`CheckConnections`, which the app sends as it comes forward): one Face ID, as the app opens. The
attempt says why it failed: "the app was not in front to ask for this device's key".

## 5. Port forwarding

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
  list ("6006 was in use here"); a port the user names is that one or none. A remote port outside
  1–65535 is refused before connecting (`checkPorts`): port 0 made the listener take a port the
  system chose while the app was told 0.
- **The app sees a forward's state and its port together** (`ForwardsModel.update` changes it
  whole): a state set before its port told a page "running at port 0", and its load of
  127.0.0.1:0 opened a page of port 0 beside the shell (2026-11-02).
- **A connection nothing on the host takes is said while the forward runs**, and the next one made
  clears it: the forward stays, as the program there may be about to start.
- **Saved forwards belong to their host and sync with it** (06-SYNC.md §1): host, both ports, what
  listens there, and whether it starts with the host's first connection on each device. A removed
  host takes its forwards.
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
  pane of its tab, is the app's own web view (05-WINDOWS.md §2).

## 6. Telnet and serial ports

> Decided with Kennt on 2026-10-27; built 2026-10-29: the telnet protocol and link
> (`engine/telnet`), the console bridge and serial port (`engine/host/console`),
> spectashell-keeper's `serial`, `telnet` and `serial-ports`, the core's opening of them (a
> program's first word `spectashell-keeper` is the keeper program of the machine,
> `hostkeeper.Itself`; OpenTelnet), the host book's connection kinds and the app's editor, cards and
> pane controls. Not yet tried on a real adapter; the iPad's USB adapters wait for Apple (below).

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
