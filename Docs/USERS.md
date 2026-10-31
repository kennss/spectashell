# USERS — how people use a terminal

> Author: Kennt Kim · Created: 2026-10-27 · Last updated: 2026-10-31
>
> Status: a working note, from a conversation with Kennt on 2026-10-27. It is drawn from how
> terminals and their neighbours are used, and from this project's own use (the GPU box, Claude
> Code, a teammate on an iPad) — not from a survey. Each pattern says what SpectaShell does for it
> today, with the section of the design that holds it ([01-DESIGN.md](design/01-DESIGN.md) and the
> documents it points to), and what it does not.
>
> Played on 2026-10-27: 2.2 to 2.5 on the M5 iPad by `UserPatternsWalkthrough` (it found the
> iPad keeping no notice for a shell behind Hosts, 04-APP.md §5); 2.1 and 2.4 on the Mac by
> hand; 2.6 with a shell the Mac held, watched and typed into from the M5 and from a teammate's
> iPad of another Apple ID (`IPadWatchWalkthrough`).

## 1. How the patterns are told apart

Six patterns cover most people, told apart by four questions:

- **Where the program runs** — this computer, or a host reached over SSH.
- **How long it runs** — a command that ends at once, or a job of hours.
- **Which device the person holds** — a Mac at a desk, an iPad, an iPhone in a pocket.
- **Alone or together** — one person, or several looking at the same shell.

| Pattern | Runs where | How long | Device | Together |
|---|---|---|---|---|
| 2.1 Local developer | This Mac | Minutes | Mac | Alone |
| 2.2 Server operator | Many hosts | Minutes | Mac, sometimes phone | Alone, sometimes a team |
| 2.3 Long jobs on a host | One or two hosts | Hours to days | Mac, then any | Alone |
| 2.4 AI coding agents | This Mac or a host | Hours | Mac, then phone | Alone |
| 2.5 Checking in from a phone | Hosts | Seconds | iPhone, iPad | Alone |
| 2.6 Sharing a shell | A host | Minutes to hours | Any | Together |

One person is usually several of them in a day: a developer is 2.1 at the desk, 2.4 when an agent
works, and 2.5 on the way home.

## 2. The patterns

### 2.1 Local developer

**Who.** Someone writing code on their own Mac: an editor beside a terminal, or a terminal that is
the editor (vim, neovim, helix).

**A typical session.** Open a tab in the project's folder, run the tests, run them again after an
edit, `git status`, `git commit`, a second pane for the server running locally, a third for logs.
Dozens of short commands an hour; the terminal is open all day.

**What they need.**

- It starts at once and keeps up: typing and scrolling never lag, a large output does not freeze it.
- Tabs and splits by keyboard, and the layout back after a restart.
- Fonts, colours and ligatures as they like them; Korean and other input that works.
- Shell integration: jump to the last prompt, copy a command's output, see which command failed.
- Find in the scrollback, clickable paths and links.

**What hurts today.** Little: iTerm2, Ghostty, Terminal and Warp are good, and two of them are free.
What remains is losing the shells when the terminal or the Mac restarts, and finding which tab
needs them.

**SpectaShell today.** Local shells live in keepers and outlive the app being quit or updated
(02-CONNECTIONS.md §1); tabs, splits and the layout come back (05-WINDOWS.md §1, 04-APP.md §6);
shell integration, find, links, Korean input, paste history, the side panel's snippets and history
(01-DESIGN.md §1.2, 05-WINDOWS.md §1); tab marks for a pane that waits or works (04-APP.md §5);
bundled fonts with Hangul, Japanese and the Nerd Fonts' icons drawn in every one, ligatures, colour
themes bundled and imported, and fonts added on one device on all of them (09-LOOKS.md).

**Gaps.** Pictures in the terminal (imgcat, kitty graphics, sixel) are out of scope (01-DESIGN.md
§1.2). Speed and polish are measured against Ghostty, which is very fast. This is the pattern where
SpectaShell needs only to be as good as the others: the Mac app is free so that it is the way in
(01-DESIGN.md §8.3).

### 2.2 Server operator

**Who.** Someone who looks after hosts: a developer with a few servers, a sysadmin with dozens, a
homelab with a NAS and a GPU box.

**A typical session.** Log in to a host, read a log, restart a service, edit a config, log out;
then the next host. Many hosts, short visits, the same commands again and again. Some hosts are
reached through a bastion; some only by password; some belong to a team.

**What they need.**

- A host book: names, users, ports, jump hosts, grouped, searchable, the same on every device.
- Keys that are easy and safe: one per device, never copied, put on a host once.
- Known hosts that are trusted once and remembered everywhere.
- Saved commands for the routine (restart, tail a log, check disk), runnable in one tap.
- File transfer without a second app.
- For a team: a shared host list, and a way to let a colleague in and out.

**What hurts today.** Host lists and keys live in `~/.ssh/config` on one machine; a phone starts
from nothing. Termius solves it with a synced vault of hosts and keys, behind a subscription and an
account. Teams share a login and its password, or nobody knows whose key is on a server.

**SpectaShell today.** The host book, groups, snippets, triggers and trusted host keys sync through
iCloud (06-SYNC.md §1); `~/.ssh/config` is read on the Mac and its hosts can be imported, and a
cloud's machines listed (AWS, DigitalOcean; 06-SYNC.md §2); one device key in the Secure Enclave,
put on a host after one password login (01-DESIGN.md §4.3, 02-CONNECTIONS.md §2); SFTP and a
two-pane file manager (03-FILES.md §1, 03-FILES.md §2); port forwarding (02-CONNECTIONS.md §5); a
group shared with a team, and Who May Log In… with each key tagged and its fingerprint shown
(07-TEAMS.md §1).

**Gaps.** Passwords and keys never sync (06-SYNC.md §1), so a new device logs in once by password
before its key is on a host; that is by design. Members of a team share the host's account in this
release (07-TEAMS.md §1); accounts of their own are proposed in
[TEAM-ACCOUNTS.md](TEAM-ACCOUNTS.md).

### 2.3 Long jobs on a host

**Who.** Someone who starts work that takes hours on a machine that is not in front of them: model
training on a GPU box, a long build, a data import, a backup, a download.

**A typical session.** Log in, start the job, watch it begin, then leave — close the laptop, go
home, come back tomorrow — and look again: is it still running, how far is it, did it fail.

**What they need.**

- The job keeps running when the connection drops, the laptop sleeps or the app quits.
- Coming back shows the screen as it is now, with its history, from any device.
- A way to see every such job at a glance, without logging in to each host.
- Word when it finishes or fails.

**What hurts today.** People learn tmux or screen for this, and every session starts with
`tmux attach -t …`. Scrolling back inside tmux is its own mode; copying is its own keys; a phone
app does not know which sessions exist. mosh keeps a link alive across networks but not across a
quit app, and only while the client runs.

**SpectaShell today.** A keeper on the host holds the shell, so it outlives a dropped connection, a
sleeping device and a quit app; the next connection replays its screen (02-CONNECTIONS.md §3).
Running lists every kept shell on every host with its last lines, on every device, with the listing
key and no login (02-CONNECTIONS.md §3); a long command's end is announced (04-APP.md §5); a pane's
progress shows on its tab. A job's end reaches a phone whose app is not running by push, sealed on
the host and sent through Calida Lab's relay once every device of the user's is away (08-PUSH.md).

**Gaps.** A host that runs no keeper (a router, some NAS) gets plain SSH, where a dropped
connection ends the shell and nothing is pushed.

### 2.4 AI coding agents

**Who.** A developer who runs Claude Code, Codex or a similar agent in a terminal, on their Mac or
on a host, often several at once, for hours.

**A typical session.** Start an agent on a task, answer its first questions, then let it work.
Every few minutes it either keeps going, stops to ask permission, or finishes. The person is
elsewhere — another tab, another task, away from the desk — and comes back when it needs them,
approves, and leaves again. At the end, they read what it did.

**What they need.**

- To know at once which agent waits for them, and to jump to it.
- To answer from wherever they are, including a phone, without losing the session.
- The session to survive everything (a sleeping Mac, a quit app), since it holds hours of context.
- The agent's work to be readable afterwards: the whole scrollback, the commands it ran.
- For agents that serve web pages (a dev server, a notebook): to open them next to the shell.

**What hurts today.** Terminals show nothing of an agent's state: a bell, at best. Leaving the desk
means losing track, or keeping the laptop open. Answering from a phone means a second app that
cannot see the Mac's sessions. tmux helps the session survive but not the person notice.

**SpectaShell today.** Tab marks: an amber dot while a pane waits, a spinner while an agent works,
the Dock and app badge counting panes that wait, Go to Next Waiting, notices under the bell, the
window's title (04-APP.md §5). Shells in keepers on the Mac and on hosts, back on any device
(02-CONNECTIONS.md §1, 02-CONNECTIONS.md §3); the iPad and iPhone list them in Running with their
last lines (02-CONNECTIONS.md §3). Pages beside a shell for an agent's web page, over a forward
(05-WINDOWS.md §2). Watching a shell from a second device without taking it (07-TEAMS.md §1).
Resuming Claude Code or Codex after a restart of the Mac, asked first (04-APP.md §6). A waiting
agent in a kept shell reaches the iPhone in a pocket by push, and a tap opens its shell
(08-PUSH.md §6).

**Gaps.** An agent's permission request cannot be answered from the notification itself; the app
is opened for it (08-PUSH.md §9). This is the pattern where SpectaShell's parts add up most.

### 2.5 Checking in from a phone

**Who.** Anyone above, away from their desk: on call, on a train, in bed. Also people whose only
computer with them is an iPad.

**A typical session.** Open the app, find the host or the session, read the last lines, type one
or two commands — restart something, approve an agent, check a disk — and close it. Seconds to a
few minutes, often with one hand.

**What they need.**

- To reach the session in two taps, already logged in or nearly.
- The screen readable on a small display, and the keys a phone lacks (Esc, Ctrl, Tab, arrows).
- Saved commands, so nothing long is typed on glass.
- To leave without breaking anything, and come back later to the same place.

**What hurts today.** Phone SSH apps start a new login every time the app was suspended, and the
session is gone. Typing Ctrl-C or a pipe is slow. The phone does not know what runs on the Mac.

**SpectaShell today.** Running shows every kept shell, its last lines and whether it waits, with no
login (02-CONNECTIONS.md §3); a keeper's pane is back within seconds of returning to the app
(02-CONNECTIONS.md §4); the key row with Esc, Ctrl, Tab and arrows, and snippets from it (04-APP.md
§4); the iPhone's own layout (04-APP.md §4); Face ID for the device key, so a login is a glance
(01-DESIGN.md §4.3). Notifications from kept shells arrive while the app is not running, by push
(08-PUSH.md).

**Gaps.** Each login asks Face ID, as the device key needs a person present (01-DESIGN.md §4.3);
listing does not.

### 2.6 Sharing a shell

**Who.** Two or more people on one problem: pair programming, an incident, a senior helping a
junior, a teacher and a class, a parent and a child.

**A typical session.** One person has a shell where the problem is. Another needs to see it — what
was typed, what came out — and sometimes to type themselves. Then they hand it back.

**What they need.**

- To watch without disturbing the person typing, at the size the shell is.
- To take the keyboard when asked, and give it back.
- To know who is watching.
- Not to give away more than that shell.

**What hurts today.** Screen sharing in a video call (unreadable text, no typing), tmux's shared
sessions (both people need an account and the same tmux), or sharing a login (everything is
given away).

**SpectaShell today.** Watch a shell another device holds and take its keyboard; the holder sees who
watches (07-TEAMS.md §1). A group shared with a team through iCloud, and members let in host by host
(07-TEAMS.md §1). Verified between two Apple IDs on 2026-10-26 and 2026-10-27.

**Gaps.** In this release a member let in logs in as the host's account and can do anything it may,
every shell of it included (07-TEAMS.md §1). Sharing one shell with a person on an account of their
own is proposed in [TEAM-ACCOUNTS.md](TEAM-ACCOUNTS.md).

## 3. Smaller groups

- **Network and embedded engineers** reach routers and boards over a serial console, and lab devices
  and console servers over telnet. Planned (Kennt, 2026-10-27; 02-CONNECTIONS.md §6): telnet on
  every device (`engine/telnet` is built), and a serial port of a Mac or Linux host held by its
  keeper, so a board's console stays open with the app closed and other devices open or watch it
  there. A USB adapter plugged straight into an iPad waits for a driver Apple approves.
- **Keyboard purists** live in tmux and vim, with their own key maps. They need every key to reach
  the program (the kitty keyboard protocol's first level is in, 01-DESIGN.md §1.2) and may keep
  their own tmux inside a keeper.
- **Data and ML people** use a terminal to start servers whose real interface is a web page
  (Jupyter, ComfyUI, TensorBoard). Port forwarding and pages beside the shell serve them
  (02-CONNECTIONS.md §5, 05-WINDOWS.md §2); they overlap 2.3 heavily.

## 4. Reading

SpectaShell is strongest where 2.3, 2.4 and 2.5 meet: work that runs for hours, on the Mac or a
host, that the person leaves and comes back to from any device. The keeper, Running with its last
lines, the tab marks and the bell, Watch, and the iPhone's key row each serve one of them; together
they are what no other terminal offers in one app. 2.1 is where SpectaShell needs only to be as
good as the free terminals, and 2.2 is where it meets Termius head on.

The largest gap these patterns shared, word reaching a phone whose app is not running — a
finished job, a waiting agent — is closed by push since 2026-10-30 (08-PUSH.md), for shells kept in
keepers.
