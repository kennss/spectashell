# The app — screens, menus, settings, attention and help

> Author: Kennt Kim · Created: 2026-10-30 · Last updated: 2026-12-13
>
> Part of SpectaShell's design, [01-DESIGN.md](01-DESIGN.md) §6, moved out of it on 2026-10-30 as
> it was; each decision keeps its date. Sections of other documents are named with them
> (`01-DESIGN.md §3.2`); a bare `§2` is this document's.

## 1. The screens

**The screens follow the design handoff in `Docs/design_handoff_sdterm_app/`** (Kennt,
2026-10-23): a sidebar (Hosts, Running, SFTP, Snippets…), a Hosts view of running shells, groups
and host cards, a terminal with a right-hand panel (Snippets, History, Info), and a status line;
the platform's controls with sdTerm's own colours (its tokens, dark and light), and two signal
colours only — green for a shell alive in a keeper, amber for one waiting for the user — and the
tint, the accent, the icon's amber since 2026-11-01 (below). Where the
handoff and the design (01-DESIGN.md and the documents of its parts) disagree on behaviour, the
design wins. Settled with Kennt the same
day, against the handoff's round 2:

- **A window's first tab is the sidebar's page, always there** (05-WINDOWS.md §1): Hosts, or the
  page the sidebar shows, then the terminal tabs, each with its host's tile, its title and its
  marks. The app opens on it (Kennt, 2026-10-24), the restored tabs behind it
  (`WindowModel.restore`; the iPad and iPhone opened on the last tab in front until 2026-10-25).
  Until 2026-10-25 the Mac's tabs were the system's window tabs, Hosts an ordinary one of them,
  closed like the others; 05-WINDOWS.md §1 says why they are the iPad's strip now.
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
  tab's marks and the bell (§5). Which device holds a shell is its card's to say. *Turned down:*
  amber for shells all held by other devices — the app's amber means "wants you", a shell held
  elsewhere is how the app is used, and most run held by no device at all.
- **A shell elsewhere waits while its program says it is blocked** (a review of 2026-10-29: a Claude
  Code waiting was amber on its tab and green in Running and on its machine's closed line, which
  therefore never opened by itself). Waiting was known only for a pane here (§5); now each keeper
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
  apart as a host's are (05-WINDOWS.md §1, A tab can be named), by what runs, then the folder, then
  a number, and a word a title says already is not said again. Ended shells stay to be seen until
  removed, or until their keeper goes by itself a day after (KEEPER.md); Running's heading offers
  Remove Ended (n) when two or more are there. *Turned down:* the last command in a title, which
  changes at every command and is on the card already.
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
- **A narrow table keeps its names readable** (2026-10-25, two panes on the iPad, 03-FILES.md §2.1):
  the file table drops the columns that leave the name under 180 points, permissions first, then the
  size, then the date (`FilesColumns.columns(fitting:gap:)`), on the iPad and, since a review of the
  Mac's two panes the same day ("Calida...Brain"), on the Mac. A half's path bar is laid out before
  its search field, which takes what is left down to 96 points, and a path longer than its room
  scrolls to its end, so the place's name and the folder shown are not cut (the iPad's read "This
  iPa", 2026-10-25). The Mac's sidebar is the handoff's 220 points at its narrowest; at 200 a
  scroller's room wrapped "Port Forwarding" and cut the sync line. The iPad's is 220 at its
  narrowest and 240 at first (Kennt, 2026-10-30: the system's, about 280, was too wide): its
  header, "SpectaShell" at 20 points bold and two buttons, takes 217, and "Port Forwarding" with
  its count 191, measured that day.
- **A desk of several panes closes the iPad's sidebar** as it comes to the front — tapped in the
  strip, opened from Running, or a desk a drag made front (Kennt, 2026-10-30): its panes need the
  width. The strip's toggle opens it again, and it stays open until another such desk comes.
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
  whose shells the user keeps: with the connection it has there, else with its listing key
  (02-CONNECTIONS.md §3), which asks no one; a host the listing key is not on yet, and that needs
  Face ID, is listed once a pane has connected to it. A host leaves its group from its menu (Move to
  Group) or by being dropped on the group page's way back, as it joins one by being dropped on the
  group.
- **A host is edited in a panel beside the hosts** (the Mac, and the iPad at a regular width; a
  sheet on the iPhone), as Termius edits one (Kennt, 2026-10-25: the sheet in front of everything
  was the weaker way): the address first beside the host's tile, which follows what is typed;
  General, SSH, Shells and Appearance in cards of fields with their icons; Save, and Connect, which
  saves and opens the host. A new host's card shows among the hosts as it is typed. There is no
  password field: a password is never kept (02-CONNECTIONS.md §2).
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
  whose keepers share the folder (02-CONNECTIONS.md §1) — was listed nowhere (2026-10-24). That
  host's listing finds the same keepers, so this Mac's listing comes first, with its boot written as
  the keeper program writes a host's (`engine/host/hostboot`; the app's `BootID` wrote the
  microseconds without their leading zeros).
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
  green the keeper badge and the running dot use. The tile had the kind's letter (L,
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
  and the app keeps it with the host, synced. The logos are Simple Icons' (CC0 1.0, 01-DESIGN.md
  §8.1), kept in `client/Icon/OS/`; CC0 frees the drawings, not the marks, which stay their owners'
  and are shown only to say what a host runs. Apple's logo stands for macOS there too, at Kennt's
  word, though Apple's guidelines keep its logo out of apps: if App Review objects, the macOS entry
  leaves the table and the laptop alone shows a Mac. Synology's and QNAP's logos are their names
  written out, unreadable in a badge, so those systems show none. Simple Icons writes an arc's flags
  run together, which CoreSVG misreads, so the script spells every path out.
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
  window has no toolbar since 2026-10-25, 05-WINDOWS.md §1). The toolbar's search and "+" had been
  the Mac's own way, which made the two apps look like two.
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
  (06-SYNC.md §1); the known_hosts line has no room for it. Keys trusted before carry neither.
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
  Solarized Dark, Solarized Light), drawn as round 3's swatches. Since 2026-10-31 they are themes
  among the bundled ones, chosen in a list (09-LOOKS.md §4.5).
- **A group may name a host to go through**, which its hosts use when their own Through is empty.
- **Saved port forwards sync through iCloud** with the hosts they belong to (06-SYNC.md §1).
- **The colours are tokens in Swift** (`SDColors`, dynamic for light and dark), not an asset
  catalog: one reviewed file, the oklch values converted exactly once, and the tile hues computed
  from the formula rather than stored per hue. They are Display P3 colours, as a browser draws the
  design's oklch on these devices' screens: the tint and the red lie outside sRGB, and clipping
  them shifts their hue.

*Phase 1 built 2026-10-23* (`client/sdTerm/Shared/Design`, `HostsView.swift`,
`HostEditorSheet.swift`, `AppSidebar.swift`, `PaneLines.swift`, `Dialogs.swift`; the Mac's
`MacChrome.swift`, `HostsWindowController.swift` (since 2026-10-25 `MacWindowController.swift`),
`MacDialogs.swift`; the iPad's `WindowView.swift`): the colours, the sidebar (Hosts and Running),
the Hosts view with both kinds of Running card, groups, host cards and `~/.ssh/config`'s hosts, the
host and group editors, the dialog and every question in it, the state, status and transfer lines,
the tab tiles and dots, and Running Shells…. The Hosts view replaces New Connection. Its Running
section lists hosts quietly (ListKept.quiet): showing it never starts a login, so a host that needs
the user shows its shells once a pane connects to it. The screens are checked against the handoff by
pictures drawn in the Mac app's tests (`ScreenSnapshots.swift`, with `SDTERM_SNAPSHOT_DIR` set),
since a preview of the iPad app timed out and running the Mac app would take over the user's own
shells.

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
  sits beside the panes when the window is wider than tall, toggled from the tab strip, and slides
  in and out as the Mac's does (Kennt, 2026-11-02: it appeared and vanished at once). Its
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
prompt and a cursor, on violet. Its three pictures (default, dark, tinted) are kept in
`client/Icon/`, and `scripts/make-app-icons.swift` makes both icon sets from them: the iPad and
iPhone's single 1024-pixel icon with its dark and tinted appearances, opaque and without an alpha
channel (the App Store refuses one); and the Mac's at every size on macOS's grid — the picture as
the rounded body, 824 of 1024 pixels with continuous corners and a shadow, since macOS draws an
icon as it is and a full square would stand out among the Dock's. The designer's welcome pictures
are not used: they are a screen flattened into an image, with its text, which the first-launch
screen (ROUND3.md §12) will draw itself.

**The icon is xeyes' eyes on amber since 2026-11-01, and the accent is that amber** (Kennt: the
violet glasses could not be found in the Dock). Kennt's design, W1 — two eyes, the prompt in one
and the cursor in the other, looking ahead (`Docs/icons/SpectaShell-W1-ios.svg`) — is the app's
icon; its dark picture puts the eyes on near-black with an amber outline, its tinted one in greys,
both drawn here from the same coordinates (`client/Icon/*.svg`, rendered to the PNGs the script
reads). W2, the cursor's eye looking in at the prompt, is the mark inside the app (`AppMark`: the
first-launch Hosts page, Settings ▸ About), drawn as a view, not an image. The accent — buttons,
links, what is chosen — is the icon's amber in the app (`SD.tint`) and on the website: one amber,
the wait's included (Kennt chose it over moving the wait to yellow). What says a shell is alive
stays green (`SD.alive`), so a running shell and a waiting one are still told apart. *Turned
down:* the wait in another colour, and the amber on the icon and the website only.

*Phase 3 built 2026-10-23*: History, triggers, Settings and port forwarding — the app's
`HistoryView.swift`, sdTermKit's `Triggers` (`TriggerBook.swift`) with `TriggersModel.swift`, the
new `SettingsView.swift` and the Mac's `MacSettings.swift`, `ForwardsModel.swift` and
`PortForwardingView.swift`, and the core's `forwards.go`, CheckPattern and TerminalTriggers.
Settled while building it:

- **The file manager stays M7** (03-FILES.md §2): the design's SFTP view is that file manager's, not
  a phase of round 3.
- **Triggers are records like snippets, with sdterm's four built in** (CUDA out of memory, a Python
  traceback, Killed, Segmentation fault) under fixed ids and dated 1970, so every device makes the
  same ones and any change on any device wins; a default is turned off, never removed, since a new
  device would make it again. *Turned down:* defaults kept outside the book with only a switch each,
  which could not be edited.
- **A pattern is checked by the core before it is kept** (CheckPattern): the terminals match with
  Go's regexp (RE2), and a pattern it cannot read fails every terminal it is given to; the app's own
  regular expressions read a different language. Triggers changed while terminals run reach them at
  once (TerminalTriggers), and a terminal on a host keeps them when it connects again.
- **The Mac's Settings is AppKit's tab view in its toolbar style** — Text, Colours, Keyboard, Shell,
  Notifications, Triggers, Agents, This Device, About — each tab one part of the same SwiftUI form
  the iPad shows whole in its sheet. Text and Colours are 09-LOOKS.md §3 and 09-LOOKS.md §4.5; About
  holds every licence shipped (09-LOOKS.md §8).
- **History's Run Again runs the command in the pane in use**, as a snippet is run, and brings that
  pane forward; it is off while no pane is open. Clear History is on the History page.
- **A host of the book is the same host by any name that goes to it** (2026-10-25, found in a review
  of History: "CalidaLab" and "calidalab" were two chips). `ssh calidalab`, an alias of
  `~/.ssh/config` whose HostName and User are the book's CalidaLab's, is that host
  (`ConnectModel.savedHost`): its commands, tab, system and keys go with it. History groups by the
  saved host's id, under its name now, and matches a command recorded by its place before to the
  host that place goes to; Failed, another kind of filter, stands apart after the hosts.
- **…and by any address of the same machine, known by its machine id** (Kennt, 2026-10-25: the iPad
  showed the CalidaLab droplet's shell as "100.64.0.10", its Tailscale address, and the Mac as
  "CalidaLab"). Connecting reads the host's machine id — `/etc/machine-id`, D-Bus's, or a Mac's
  `IOPlatformUUID` — with its system, and the app is given a digest of it, never the id
  (`Opened.host_machine`). A saved host keeps the machine it was seen to be (`SavedHost.machine`,
  synced), another address the machine it was seen to be on this device (`HostBook.seen`); an
  address seen to be a saved host's machine, with its user, is that host: its tab, Running card,
  tile and History go with it. Two saved hosts of one machine leave it to neither. *Turned down:*
  the host key, which the user proposed first — one machine holds several (ECDSA, Ed25519, RSA) and
  shows the one the connecting side trusts: the Mac trusted the droplet's Ed25519 key in
  `~/.ssh/known_hosts` for its public address and its ECDSA key in sdTerm's for the Tailscale one,
  and the iPad had trusted none for the public address. *Cost:* an address is known as its host only
  once each has been connected to after this build, on some device for the saved host.
- **A shell kept on a host is named after the saved host it was opened from, on every device**
  (2026-10-27, played on the Mac, the M5 iPad and a teammate's iPad: the GPU box saved twice, by its
  LAN address and its Tailscale one, both in a team's group, and the Mac's "GPU Box TEST team" shell
  was "GPU Box LAN" on the teammate's iPad). Each device lists a machine's keepers by each of its
  addresses and named a shell after whichever listing it showed first, by address order, so the name
  followed which addresses that device reached. The app now gives a new keeper its saved host's id
  (`TerminalOpen.origin`), which the keeper keeps as given whoever attaches later (KEEPER.md §3,
  `origin`) and hands back in its listing and on attaching (`KeptTerminal.origin`,
  `Opened.keeper_origin`); the pane, its tab, its Running card and its History are named after that
  host when the device's book has it (its own, or a team's group, whose hosts keep their ids), and a
  saved layout keeps it. Running shows the shell under that host's listing when it reached it, so
  Watch goes through it; else under the address that did, still named after its origin, and a host's
  card counts and continues the shells named after it. A keeper started before, or from a host not
  in the book, is named by its address as before.
- **A host saved with no user gets the user its first login was as** (Kennt, 2026-10-25: the iPad
  named MacbookPro's two shells, opened on the Mac as `kennt@100.64.0.30`, by their address). No
  user is each device's own — the core logs in as `$USER`, the Mac's login name, an iPad's "mobile",
  which is no one's on a host — so a host saved on the Mac with none was another login on the iPad,
  and one that would fail there. The core says who a connection logged in as (`Opened.login_user`);
  the first login to such a host writes that user in (`noteLogin`), which syncs, and its keep-shells
  and agent-pages choices follow it to its new key. Until then no user, on either side, is read as
  this device's own: `100.64.0.30` and `kennt@100.64.0.30` are one login on the Mac. *Turned
  down:* reading no user as this device's own and writing nothing, which names the shells on the Mac
  but leaves the iPad logging in as "mobile".

## 2. Menus and keys

The Mac's menu bar holds every shortcut (`MainMenu.swift`); the iPad's commands are the same items
with the same keys (`sdTermApp.swift`, shown when Command is held on a hardware keyboard), less the
Mac's windows. The complete list, menu by menu, is the user help's Keyboard shortcuts
(`Docs/help/shortcuts.md`), which a test keeps equal to the menu bar (§7).

- **SpectaShell** — Settings… (Command-,), Quit.
- **Shell** — New Window (Mac), New Tab (Command-T), New Desk (Shift-Command-T), New
  Connection… (Shift-Command-K), Split Left and Right (Command-D), Split Top and Bottom
  (Shift-Command-D), Equalize Splits (Control-Command-=), Zoom Pane (Shift-Command-Return; Show
  All Panes while one is), Open Location… (Command-L), Rename Desk… (Shift-Command-R), Close Tab
  (Command-W), Close Desk (Option-Command-W), End Shell, Close Window (Shift-Command-W, Mac); the
  iPad's Shell holds the Window menu's desks and tabs too (05-WINDOWS.md §1).
- **Edit** — the platform's Undo, Redo, Cut, Copy, Paste and Select All; then the terminal's own
  commands (TerminalKit's `TerminalAction`): Paste from History… (Shift-Command-H), Find…, Find
  Next and Previous (Command-G, Shift-Command-G), Previous and Next Prompt (Shift-Command-Up and
  Down), Select Output (Shift-Command-A), Copy Output, Clear to Start (Command-K: the history and
  the screen above the line being typed are erased and that line moves to the top, as in macOS
  Terminal and iTerm2; the program is not told).
- **Snippets** — the first nine snippets of the host in use (Control-Option-1 … 9), Edit Snippets….
- **View** — Bigger and Smaller Text, Actual Size, Show Status Line, Show Side Panel
  (Option-Command-I), Go to Next Waiting (Shift-Command-U).
- **Window** — Select Previous and Next Desk (Shift-Command-[ and ]), a desk by its number
  (Command-1 … 9), Select Previous and Next Tab of the pane in use (Control-Shift-Tab and
  Control-Tab), and the platform's own.
- **Help** — SpectaShell Help (Command-?, §7).

**The terminal's commands go through the responder chain, on the iPad too** (2026-10-28). A menu
item, or the iPad's command, sends the action's selector to the first responder, and the terminal
view that holds the keyboard answers and validates it; a view that took the keys itself would answer
before the menu. *Evidence:* until then the iPad had none of the Edit and View commands, and Paste
from History could not be reached there at all (found while writing the user help).

*Changed from the first plan:* no Connect to ▸ submenu — the host book is the Hosts page, reached by
New Connection…, and on the iPad's key row by its Hosts key; no Ports item — a pane's ports are on
its status line and in the side panel.

## 3. Settings

> The font and the colours are [09-LOOKS.md](09-LOOKS.md)'s (2026-10-31, built the same day): the
> bundled fonts and the fallback, ligatures, line spacing and the Chinese font, the themes and
> Minimum Contrast, importing, and how they sync.

The platform's Settings window (Mac) and screen (iPad, iPhone), from the logic of sdterm's Terminal
Options (`StyleManager.swift`'s Terminal section): the font and its text size, the colours
(09-LOOKS.md), Option as Meta, the bell, the scroll bar, the key row, shell integration,
Notifications (Notify This Device and the rules of what is announced, 08-PUSH.md §3.3; Notify When
a Command Ends moved there), triggers, and Agents: the commands that add the pages beside a shell
to Claude Code or Codex, to copy (05-WINDOWS.md §3). Snippets, kept on their own page, and triggers
keep sdterm's fields (name, text, enter, hosts; pattern, highlight, notify) and are edited in the
app, since an iPhone has no text file to open.

**The app has an appearance of its own: Automatic, Light or Dark** (Kennt, 2026-10-24), at the top
of Colours, on each device. The themes colour the terminal only, so a user looking for dark
mode chose Basic Dark and got a dark terminal in a light app. The windows and their sheets take the
choice (`preferredColorScheme` on iOS, `NSApp.appearance` on the Mac), and the terminal's Automatic
follows it; the colours a program is told when it asks (OSC 10, 11) follow it too, on the
iPad and iPhone as on the Mac. On the iPad, Settings opens from a gear in the sidebar's header as
well as from the device row, which did not look like a button.

**The Mac asks before it quits, unless told not to** (Kennt, 2026-11-07): Settings › Shell › Ask
Before Quitting, on at first. ⌘Q sits beside ⌘W, and quitting closes every window, though the
shells stay in their keepers; the question says so, and its "Don't ask again" turns the setting
off. It does not ask when macOS logs out, restarts or shuts down (the quit event names a reason),
or when Sparkle quits to install an update the user chose (`Updater.isRelaunching`).

## 4. The iPad and iPhone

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

## 5. Attention and notifications

sdterm's attention rules (`attention.go`) come as logic: a pane whose program waits for the user
(agent status `blocked`, a notification) gets a mark on its tab until it is looked at; Go to Next
Waiting jumps to it; a command that ran longer than the rules' time says "Finished — 2 h 13 min"; a
burst of notifications is one. What is posted to the system follows the user's rules, Settings ▸
Notifications, the same rules keepers push by (08-PUSH.md §3.3): what they turn off is still a mark
and a notice. A notification for a pane not in front, or while sdTerm is not the
front app, goes to the system's notification centre; on the iPad and iPhone only while the app
still runs (02-CONNECTIONS.md §4).

**Once the device is away, a keeper that pushes is the one sender** (2026-10-30, 08-PUSH.md §4.3).
After a device told its keepers it went away — the iPad or iPhone leaving the screen, the Mac
locked or idle (`MacPresence`) — a pane whose keeper pushes (Opened's `keeper_pushes`) on a host
with files for the user's receiving devices keeps its marks and notices but posts nothing
(`Attention.leftToKeeper`); the push will. What a host pushed is a notice under the bell too, on
every device, taken from the system's Notification Center (08-PUSH.md §6); the iPhone's bell is on
Hosts and in the terminal's header. A notification, pushed or posted, for a pane in view is
not shown; looking at a pane removes its delivered ones; a posted one's identifier is its keeper's,
so a later one replaces it; a tapped push whose shell is not open here opens it from its host
(`Attention.openKept`), watched when another device holds it.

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

## 6. Coming back

*Built in M1 (2026-10-23), on the Mac.* The layout is SiliconDesk's saved windows with each pane
named by its shell's keeper id, which a local shell keeps across launches; each window carries the
boot it was saved in and each pane its folder and its resume command (`SavedLayout.swift`). A
shell left in a keeper that no saved window names gets a window of its own, so none is left
without one.

At launch the app rebuilds its windows from the saved layout, and every pane reattaches to its
keeper at once, on this device and on hosts (Kennt, 2026-10-24): a tab in the background keeps its
marks and the Dock's and Home Screen's badge (§5), which a pane not attached cannot have. The hosts'
logins asking at the same moment take one Face ID (02-CONNECTIONS.md §2). A pane whose keeper is
gone after a restart of its machine is offered to be reopened (02-CONNECTIONS.md §1,
02-CONNECTIONS.md §3). *Turned down:* attaching a host's panes only when their tab is first shown,
which this section said until then and the app never did — it would ask for Face ID tab by tab, and
leave the background tabs' marks empty.

## 7. Help

**The user help is Markdown in `Docs/help`, shown in the app as SiliconDesk's Help Viewer shows its
documents** (Kennt, 2026-10-27: "SD 의 help처럼"). The page beside the documents has a search field
over the list of documents in their groups — Using SpectaShell, the start page; Guides; Reference —
and the document drawn from its Markdown, with Back and Forward above it. `Docs/help/contents.md` is
the list: each `##` heading a group, each link under it a document. The folder is bundled as the
app's `help` (`client/project.yml`), so the documents read in the app are the ones GitHub shows, and
a document's third line, the repository's author line, is shown as "Calida Lab · For SpectaShell
0.5.0 (1) · Last updated: <date>", as sdhelp shows its user help (SiliconDesk
`Docs/apps/sdhelp.md`): the version is the app's (`AppName.version`), and the website's manual says
the same on every page, so a reader can match the help to the app (Kennt, 2026-10-30). It is reached
from the sidebar's foot on the Mac and the iPad, from Settings on the iPhone, and from the Help menu
— the Mac's SpectaShell Help and the iPad's, Command-? on both. The window keeps its place in it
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

**`Docs/help` is the help's one source; the website's manual is made from it** (Kennt, 2026-10-30).
`scripts/build-manual.py` writes the manual's pages (`/spectashell/manual/` on calidalab.ai) from
these documents and `contents.md`, and a page there is never edited by hand. *Why:* the help
changes in the commit that changes the app, where the tests above keep it true; the app's help must
open with no network and describe the version installed; and an app that fetched its help from the
website would reach a place the security page does not list. A manual made from the release's
commit is the help of the app people download. The manual is in English only, as the help is; the
Korean pages link to it and say so (Kennt, 2026-10-30). Its pages carry the product pages' menu and
foot, the manual marked in the menu, so the manual reads as part of the site, not a site beside it
(Kennt, 2026-10-31); a change to that menu is made in the script too.
*Turned down:* the website as the source, which can be corrected without a release but then
describes an app other than the one installed.

**The privacy policy and the support page are documents of this repository** (Kennt, 2026-11-01).
`Docs/site/privacy.md` and `Docs/site/support.md`, written as the help is, become
`/spectashell/privacy/` and `/spectashell/support/` by `scripts/build-manual.py`, linked from every
English page's foot. *Why:* App Store Connect asks for both addresses; a policy is a statement whose
history matters, and a commit dates each change; and it describes the app, so it changes in the
commit that changes what the app keeps or sends, as the help does. Each says only what the help and
the design already say: the relay's holdings and their 180 days and 7 nights of backups (08-PUSH.md
§5.4, 08-PUSH.md §7.1), the website's 14 days of server logs, its fonts from Google Fonts and
jsDelivr.

**The menu is made in one place and folds on a narrow screen** (Kennt, 2026-11-01).
`build-manual.py`'s `nav()` is the menu of every English page: the manual's and Docs/site's pages
use it, and the design pages' build imports it for the product pages and Security, with the foot's
links. At 1080 pixels or narrower — the nine links wrapped at 1024 — its `menu.js` folds the links
behind a button, "Get notified" staying beside it; Escape, a link, a click outside and a wider
window close it. *Why:* on a phone the wrapped menu took 190 of the first screen's 844 pixels; and
kept in three places, a menu drifts, as Security's did. The fold is the script's, so without it the
links wrap as before and are never out of reach.

**The website's videos are recorded from scenes, in simulators, against a demo host** (Kennt,
2026-11-01). `scripts/site-media` plays each scene against `core/cmd/sitehost`, the core's test
SSH server on this Mac's loopback, as `sam@studio`, its home `/Users/Shared/sam` of demo projects.
A scene's UI test in `SiteScenes.swift` gets it ready; the take is recorded with `simctl` after the
test, as the recorder gets no frames while a UI test holds the simulator; the script encodes the
web video. *Why:*
the site must show the app moving, as getmoshi.app does, one video for each claim; the videos of
2026-10-31, shot by hand on two devices over an evening, were out of date the next day, when the
accent changed. A scene is recorded again by a command. A demo host shows no user, path or file of
the Mac's. It takes keys only — the recording simulators', put there by `studio.sh authorize` — as
it runs what it is asked with no sandbox; a password-protected one was refused by Claude Code's
safety check as a remote-execution surface (2026-11-01), rightly. *Turned down:* a Linux container,
whose Docker Desktop would not start without someone at the screen.

**Every video shows its devices, at their true sizes** (Kennt, 2026-11-01: "the device should stand
out, and the sizes differ"). `scripts/site-media/compose.py` puts each recording in a drawn MacBook
Pro, iPad Pro or iPhone Pro, the screens at their real sizes to each other, on the site's
background. *Why:* a screen alone did not say which device it was; side by side, an iPad and an
iPhone looked the same size. The devices are drawn there; Apple's product images have terms of
their own.

**The Mac app has a demo mode, for its recordings: `SPECTASHELL_DEMO` names a folder** (Kennt,
2026-11-01, over a separate macOS account). Launched so (`DemoMode.swift`), the app keeps its files
in that folder, its settings in a suite of their own (`AppDefaults.store`), its device and listing
keys under a Keychain service of their own that never asks for the owner, its `~/.ssh` and this
Mac's keepers in that folder too, with no SSH agent, This Mac's files at the folder's `home`; and it
starts no iCloud sync and no push. `scripts/site-media/shoot.sh mac` launches it with
`macdemo.py`'s world and records its window alone (`window.swift`, `screencapture`). *Why:* the Mac
app's pictures are made on the developer's Mac, where the app is also theirs; run as itself it
showed their hosts and their computer's name and would have synced the demo's hosts into their
iCloud. Checked on 2026-11-01: the user's settings, files and device key were unchanged after a
recording. *Turned down:* a macOS account of the demo's, a login by hand at each recording.

**The core takes the app's environment from Start, not from its process** (2026-11-20). The app
sends it as it is when it starts the core (`Start.environment`), and the core reads it for this
Mac's keepers' folder, its shells and the SSH agent. *Why:* linked as a C archive, Go takes its
own copy of the environment when the app is loaded, before any of the app's code runs, so the demo
mode's changes never reached the core: a demo window opened the developer's own local shells as
its tabs, listened for pages in their keepers' folder and could use their SSH agent (seen on
2026-11-20; `TestTheEnvironmentIsTheOneStartGives`). The Mac demo is the Release build signed with
the Developer ID, kept in `~/Library/Caches`, off the Desktop, and starts no update check: macOS
keeps one privacy grant a bundle id, checked against the signature it was given to, so a Debug
build of the demo asking for the Desktop replaced the installed app's grant, and its shells lost
the Desktop until it was given again.

**The sitemap's SpectaShell entries are made from the pages, at each deploy** (Kennt, 2026-11-01).
`scripts/build-sitemap.py` rewrites them in a copy of calidalab.ai's `sitemap.xml` from every page
under `/spectashell/` and `/ko/spectashell/`: its address from the page's canonical link, its
languages from its hreflang links, and a date only where the page states one (a document of the
manual). The other products' entries are kept as they are. *Why:* kept by hand, the sitemap named 4
of the 23 pages on 2026-11-01, the manual and four product pages missing. A date guessed from the
build would be wrong for most pages, and search engines stop trusting a sitemap whose dates are.
