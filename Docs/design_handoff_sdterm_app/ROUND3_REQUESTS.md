# Round 3 — what the design still needs

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-10-30
>
> For the designer of `sdTerm v2` (this folder's `README.md`). Round 2 is accepted as the direction;
> this page lists the changes it needs and the screens it has not drawn yet. Every screen comes in
> dark and light, for the Mac, the iPad (landscape and portrait) and the iPhone, with round 2's
> tokens. `Docs/design/01-DESIGN.md` decides behaviour; this page only says what each screen must
> hold. Data named here exists in the app today unless it says "new".

## 1. Changes to round 2

### 1.1 The Mac's tabs are the system's window tabs

Decided with Kennt on 2026-10-23 (05-WINDOWS.md §1 stays): the Mac keeps macOS's own tab bar, so
sdTerm cannot draw its tabs. Please redraw frames 1a–1f with what a system tab can hold:

- **A title**, which may start with a small image: the host tile at about 14 pt, drawn into the
  title. Nothing else on the left.
- **One accessory view on the right**: the 7 pt status dot (amber waiting, tint running in a
  keeper, faint idle).
- **The Hosts tab is an ordinary tab**: it can be closed like any other, and comes back from the
  sidebar's Hosts row or from ⇧⌘K. It has no fixed width and is not pinned first.
- The "+" at the end of the bar is the system's (New Tab).

The iPad keeps its own tab strip as drawn in round 2.

### 1.2 Running cards: a preview only for shells open on this device

Decided with Kennt on 2026-10-23. A keeper holds a shell's output as bytes, not as a screen, so
the last lines can be shown only for a shell this device has open in a pane. Please draw both
kinds of Running card:

- **Open here:** as round 2 — the preview strip, the name, host and folder, and the state.
- **Not open here** (kept on a host with no pane on this device, or held by another device):
  no preview strip. What is known: the program running in it now ("claude", "btop", "bash" at its
  prompt), its folder, how long it has run, and whether its program has ended. A shell held by
  another device should say so ("on Mac", "on iPad"). The card is shorter; please make the grid
  read well when both kinds are mixed.
- **Waiting** (amber) is known only for shells open on this device. A card for a shell not open
  here never shows amber.

### 1.3 Sidebar rows only for screens that exist

A row whose screen is not built is not shown. Rows come in as their screens are designed (§3–§6
below). The trial card waits for the purchase (01-DESIGN.md §8.3, milestone M6) and is never on the
Mac.

### 1.4 What exists today and needs a place in the new layout

- **Rename Tab…** (⇧⌘R, and the tab's menu on the iPad): a tab keeps a name the user gave it until
  cleared. The tab's menu needs it.
- **Send to Host** (iPad, iPhone): files from Files or photos from the library are uploaded into
  the user's Downloads on the host of the pane in use, and their paths typed. Today it is a button
  in the window's bar. In round 2's layout it could be the terminal's ⋯ menu, the key row, or the
  SFTP view's Upload; please choose.
- **The transfer line** under a pane (one per file: direction, name, progress, size, Cancel; a
  failed one says why with Dismiss) — round 2's SFTP transfer line, also under a terminal pane.
- **The keep-shells question** on the first connection to a host (§2.6).

## 2. Hosts

### 2.1 Host editor

New Host and Edit Host. A sheet on the Mac and the iPad; a pushed screen on the iPhone.

| Field | Kind | Notes |
|---|---|---|
| Name | text, optional | Shown on the card; empty: the address names it |
| Address | text, required | Host name, IP address, or on the Mac a name from `~/.ssh/config` |
| User | text | Required on the iPad and iPhone (there is no local user to default to) |
| Port | number, optional | Empty means 22 |
| Through | text, optional | Hosts to go through, as ProxyJump writes them: `[user@]host[:port], …` |
| Kind | choice (new) | Linux, macOS, NAS, Router, Database, Raspberry Pi, Other. Gives the tile's letter (§2.3). Linux and macOS are set by themselves after the first connection; the user may change any |
| Colour | hue (new) | The tile's hue; defaults to the kind's (§2.3) |
| Group | choice (new) | None, or one group (§2.4) |
| Keep shells running | three states | Ask on first connection (default), Keep running (a keeper on the host), Plain shells |
| Forward the SSH agent | switch, off | When on, a warning: anyone with root on the host can use your keys while connected |

Also on Edit Host, read-only: the host key(s) trusted for it (algorithm, fingerprint), and
"Remove Host" (destructive). Save is enabled when the address is given (and the user, on iOS).

### 2.2 The host card's ⋯ menu

Connect · Running Shells… (only when its shells are kept) · Keep Shells Running (a check) ·
Edit… · Copy SSH Command · Remove (destructive). On iOS the same as a context menu on a long press.

### 2.3 Kinds, letters and hues

Round 2 used L, M, N, R, P and π. Please fix the set:

| Kind | Letter | Default hue |
|---|---|---|
| Linux | L | 160 |
| macOS | M | gray (round 2's Mac colours) |
| NAS | N | 250 |
| Router | R | 30 |
| Database | D (round 2 had P for Postgres) | 250 |
| Raspberry Pi | π | 30 |
| Other | the name's first letter | 300 |

### 2.4 Groups (new)

A group is a name, a hue and, optionally, a host to go through for all its hosts ("Work · 5 ·
via bastion"). Needed:

- **Creating, renaming, recolouring and deleting** a group. Deleting keeps its hosts, ungrouped.
- **Opening a group:** its hosts, as the Hosts grid shows them, with the group's name as title.
- **Moving hosts** into and out of a group: from the host editor, and by dragging a card onto a
  group on the Mac and the iPad.

Groups sync through iCloud with the hosts.

### 2.5 Hosts from `~/.ssh/config` (Mac only)

The Mac also lists the hosts of the user's `~/.ssh/config`. sdTerm reads that file and never
writes it, so these hosts cannot be edited in sdTerm. Please show them in the Hosts view, marked as
coming from the file (a section of their own, or a mark on the card), with a menu of Connect,
Running Shells…, Keep Shells Running and Copy SSH Command. They do not sync.

### 2.6 The keep-shells question

Asked the first time the user connects to a host (02-CONNECTIONS.md §3):

- Title: "Keep shells running on gpu-box?"
- Text: "sdTerm can put a small program, spectashell-keeper, in ~/.local/share/spectashell on the host. Its
  shells then keep running when the connection drops or sdTerm leaves the screen, and come back
  with their screen. Without it, a shell there ends with its connection."
- Buttons: Keep Shells Running (default) · Plain Shells.

### 2.7 Running Shells… for one host

The keepers on one host, oldest first: each with the program running now, its folder and whether
it ended. Choosing one opens it here, taking it from whoever held it. While listing: a progress
state; errors (cannot connect) in place. On the Mac and iPad a sheet; on the iPhone pushed.

## 3. Snippets

Round 2 drew the right panel's list. Still needed:

- **The library** (sidebar row Snippets; the iPhone's Snippets tab): all snippets, grouped, with
  search; add, edit, delete, reorder.
- **The editor.** Fields, as sdterm's: Name; Text (several lines, monospace); Press Return after
  it (a switch: Run sends the text and Return, Paste sends only the text); Hosts (All hosts, or
  chosen hosts — then the snippet shows only in their panes); Group (a name).
- **The iPhone's snippets sheet**, from the key row's `{ }` key, over the terminal.
- **Empty state** of the library and of the panel.

Snippets sync through iCloud.

## 4. Keys and Known Hosts

### 4.1 Keys

- **This device's key**, made on the device (in the Secure Enclave where there is one) and never
  leaving it: its type, fingerprint (`SHA256:…`), comment ("sdTerm on Kennt's iPad"), when it was
  made. Actions: Copy Public Key, Share Public Key. A host learns it by one password login, after
  which sdTerm offers to put it in the host's authorized_keys.
- **Earlier keys** of this device (replaced keys, which sdTerm removes from a host when it puts
  the new one there): listed under the current one, for reference.
- **On the Mac only:** the keys in `~/.ssh` and in the SSH agent, read-only (file name, type,
  fingerprint), since sdTerm uses them but does not own them.
- There is no import of private keys and no synced key vault (01-DESIGN.md §1.2): please do not add
  one.

### 4.2 Known Hosts

- **The host keys sdTerm trusts** (synced between the user's devices): host as known_hosts names it
  ("gpu-box", "[nas]:2222"), algorithm, fingerprint, and Forget Key. Search.
- **On the Mac only:** the user's own `~/.ssh/known_hosts`, read-only, marked as such.
- A host whose key changed is refused (§7.2); the list should make that host findable.

## 5. Port Forwarding (new behaviour)

Not in 01-DESIGN.md yet; it will be decided with this design. What the screens must allow:

- **Forward a port a host listens on to this device**, from the Info panel's "Forward" and from a
  port in the status line: it opens at `localhost:<port>` here (another local port if that one is
  taken), with "Open in Browser".
- **The forwards running now**: host, its port, the local address, how long, Stop.
- **Saved forwards** per host, started with its first connection: local port, the host and port to
  reach from there (often `localhost:8188`), on or off.
- **iPad and iPhone:** a forward lives only while sdTerm runs in the foreground; the screen should
  say so where it matters.

## 6. History

Round 2's sidebar has History but no screen. Proposed (please confirm or replace): **commands run
in every shell**, from shell integration's marks, newest first — the command, its host and
folder, its exit (✓ ✗ as the gutter), how long it took, when — searchable, with Run Again
(types it into the pane in use) and Copy.

## 7. Questions a connection asks

Today these are plain sheets (Mac) and alerts (iPad, iPhone). Each needs a design:

### 7.1 A host key never seen

"Trust gpu-box?" — never connected to before: the key's algorithm and fingerprint, to check
against the host's own if the user can. Trust and Connect · Cancel.

### 7.2 A host key that changed

The connection was refused. The key presented and the key trusted (both fingerprints), the warning
that someone between could present a different key too, and Forget Old Key… (destructive, with a
confirmation) · Cancel.

### 7.3 Secrets

- **Password** for user@host.
- **A key's passphrase**, naming the key file.
- **A host's own prompts** (keyboard-interactive, e.g. a one-time code): the host's name and
  instruction above, then one or more prompts, each hidden or shown as the host says.

Each: a secure field, Continue · Cancel. Nothing is stored.

### 7.4 Putting this device's key on the host

After a password login: "Log in to gpu-box with this device's key from now on?", with the key's
fingerprint. Add Key · Not Now.

### 7.5 Face ID

The system's own prompt, before this device's key signs; nothing to design beyond its reason text
("connect to gpu-box").

## 8. A pane's states

The pane shows a line under the terminal for each; please give each its look (round 2 drew only a
running pane):

| State | Text today | Actions |
|---|---|---|
| Connecting | (empty pane) | — |
| Reconnecting (a keeper's pane after the connection dropped) | "Reconnecting to gpu-box…" | — |
| Taken by another device | "The connection to gpu-box ended." (on the Mac's own shells: "Another device took this shell over. It still runs there.") | Take Back |
| Connection lost (plain shell) | "The connection to gpu-box ended: " and the reason | Reconnect |
| Host key changed | "Could not connect to gpu-box: " and the reason | Forget Old Key…, Reconnect |
| The shell ended | "Process exited with code 3", or "Process ended by SIGHUP" | Reconnect (host) |
| The keeper ended | "This shell on gpu-box has ended." | — |
| The keeper is gone after a host restart | "gpu-box restarted, and this shell ended with it." | Reopen (opens it again in its folder, resuming Claude Code where it was) |
| Could not open | "Could not connect to gpu-box: " and the reason | Reconnect |

The texts may change with the design; the states and actions are fixed.

## 9. Settings

Mac: the Settings window. iPad: a sheet. iPhone: the Settings tab. Sections and controls that exist
today:

- **Text:** font (SF Mono, D2Coding, the Mac's monospaced fonts, fonts added from Files on iOS),
  size (stepper); D2Coding's licence.
- **Colours:** scheme (Automatic and the others, each with a swatch).
- **Keyboard:** Use Option as Meta; on iOS the key row's keys (choose and order) and whether it
  shows with a hardware keyboard.
- **Bell and Scrolling:** bell, scroll bar.
- **Shell:** shell integration; notify when a command ends (after 10 seconds, 20 seconds, 1 minute,
  5 minutes, never).
- **Triggers** (new screen): patterns that highlight a line or notify, each with a name, the
  pattern, highlight on or off, notify on or off.
- **iCloud:** Sync Through iCloud (switch); status — Off, Not signed in to iCloud, Syncing…, Up to
  date with the time, or a problem's sentence; Sync Now.
- **Purchase** (iOS only, §10).

## 10. Trial and purchase (iPad and iPhone only)

From 01-DESIGN.md §8.3; the copy is decided:

- **Before the trial starts:** "Try everything for 14 days. When the trial ends, the shells already
  running keep working; opening a new shell or connection needs sdTerm 1 ($24)." Start Trial.
- **During the trial:** the days left in Settings (and round 2's sidebar card). No nagging.
- **After it ends:** the purchase is offered only when a new shell or connection is asked for.
  Panes already open and shells kept in keepers stay usable.
- **The purchase sheet:** "sdTerm 1: yours to keep, with all 1.x updates; sdTerm 2 at 50% off for
  owners." Price from the App Store. Buy · Restore Purchases. Never the word "lifetime".
- **Bought:** Settings says so; nothing else changes.

## 11. iPhone

- **The tab switcher** (the tab-count button): round 1 had a first pass; please bring it to round
  2's look. Each tab: its tile, title, state dot, and a preview where the shell is open here.
- **Panes in a tab** ("pane 1 of 2"): how the user moves between them.
- **Send to Host** and **Rename Tab…** in the terminal's menu.

## 12. Empty and first-launch states

- **No hosts yet** (iPad and iPhone; the Mac shows its `~/.ssh/config` hosts): what sdTerm does,
  New Host, and that hosts added on another device arrive through iCloud.
- **No shells running:** the Running section's empty look.
- **iCloud not signed in:** where it is said, without blocking anything.
