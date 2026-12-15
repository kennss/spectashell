# SpectaShell — a terminal for the Mac, the iPad and the iPhone

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-12-16
>
> SpectaShell, of the Specta family, is the app's name; sdTerm is the name of its code
> ([AGENTS.md](AGENTS.md)).

<p align="center">
  <img src="client/Icon/AppIcon-1024.png" alt="SpectaShell's icon" width="128">
</p>

<p align="center">
  <a href="https://www.calidalab.ai/spectashell/">Website</a> ·
  <a href="https://github.com/kennss/spectashell/releases/latest/download/SpectaShell.dmg">Download for the Mac</a> ·
  <a href="https://testflight.apple.com/join/wMgwwcKb">TestFlight for the iPad and iPhone</a> ·
  <a href="https://www.calidalab.ai/spectashell/manual/">Manual</a>
</p>

SpectaShell is a terminal and SSH client made of each platform's own controls. On the Mac it opens
local shells; on every device it reaches any machine you can log in to over SSH, with nothing to
install there first. Where a host allows it, a small program, the keeper, holds each shell and its
last output, so the shell goes on when the connection drops, the iPad sleeps or the app quits, and
comes back with its screen on any of your devices. It marks a coding agent — Claude Code, Codex —
when it waits for you, and can tell your iPhone when a program on a server needs you.

It is in a free public beta, with no account and no sign-up: the Mac app is a notarized download
that updates itself, and the iPad and iPhone app is on TestFlight. The App Store version comes
after the beta.

## Why I made it

One day my terminal offered an update, and I clicked Install without thinking. It restarted, and
nine sessions went down with it. The work running in them had stopped, and I had to bring every one
of them back by hand. It drove me up the wall.

My agents were running for longer and longer stretches, but the moment I left my desk, I lost them.
I couldn't pick up where I'd left off from another MacBook, my iPad, or my iPhone. I couldn't even
tell when an agent had finished, or when it was waiting for my permission.

Eventually I'd had enough and decided to build my own. It started as a tool just for me. I use it
every day and I'm happy with it, so now I'm sharing it.

![Claude Code, Codex and a page of the dev server's port in one desk on the Mac](Docs/readme/desk-mac.jpg)

## What it does

- **Shells that keep running.** `spectashell-keeper` runs as you, in your home folder, one process
  per kept shell: no root, no system service, no network port. Its socket is in a folder only you
  can open, and the app reaches it only through your own SSH login. A host without it works over
  plain SSH.
- **Coding agents, marked when they wait.** Claude Code and Codex report their state themselves;
  a waiting agent turns its pane, tab, desk and host amber. Any program's own notifications
  (OSC 9, 777, 99) show too. There are no hooks to install.
- **Notifications from hosts.** A host's keeper notices a program asking for you, a task done or a
  long command ended, with no app attached, and seals the notification on the host to a key only
  your device can open (HPKE, RFC 9180). The relay between them never sees what it says, nor the
  host's name or its commands.
- **Pages beside the shell.** A port of the host opens as a page beside its shell, through the SSH
  connection. An agent in a kept shell can open, read, click, type in and screenshot that page.
- **A full SSH client.** Two-pane SFTP, local port forwarding, jump hosts, snippets, triggers,
  command history, serial ports and telnet, import from `~/.ssh/config`, DigitalOcean and AWS.
- **Your own iCloud, and teams.** Hosts, groups, snippets, triggers and trusted host keys sync
  through your private iCloud database. A group of hosts can be shared with a team, and a teammate
  can watch a shell or take its keyboard.
- **Keys that stay on the device.** Each device makes its own key, in the Secure Enclave where it
  has one; private keys never leave it. Passwords are never stored: the login dialogs take the
  system's AutoFill, so your password manager keeps them.

<p align="center">
  <img src="Docs/readme/sessions-ipad.jpg" alt="A training run kept on a GPU host, on the iPad" height="320">
  <img src="Docs/readme/notifications-iphone.jpg" alt="A host's notification that Claude Code needs permission, on the iPhone's Lock Screen" height="320">
</p>

It runs on macOS 15, iPadOS 18 and iOS 18 or later. A host is any machine reachable over SSH; the
keeper runs on Linux and macOS hosts, x86-64 and ARM64. What it leaves out on purpose — Mosh,
saved passwords, pictures in the terminal and the rest — is in
[What SpectaShell does not do](Docs/help/limits.md), each with the reason.

## How it is made

- **One emulator, in Go.** The terminal engine — the emulator, the frames of changed rows the views
  draw, shell integration — is built for Apple platforms and linked into the app as
  SDCore.xcframework, so there is one emulator, not a Go one and a Swift one. The views apply its
  frames and never parse terminal output.
- **SSH is Go's** (`golang.org/x/crypto/ssh`), in the core beside SFTP and port forwarding.
- **The app is Swift 6 and SwiftUI**, native on each platform: the Mac app is distributed directly,
  notarized and not sandboxed, since a sandboxed shell cannot reach your own files; the iPad and
  iPhone app goes through the App Store and opens remote shells only.
- **Calida Lab runs one server**, the push relay, used only by devices that turn notifications on.

The design, and the decisions behind it with their evidence, is in [Docs/design](Docs/design),
numbered in reading order: [the whole in brief](Docs/design/01-DESIGN.md), then
[connections](Docs/design/02-CONNECTIONS.md), [files](Docs/design/03-FILES.md),
[the app](Docs/design/04-APP.md), [windows](Docs/design/05-WINDOWS.md),
[sync](Docs/design/06-SYNC.md), [teams](Docs/design/07-TEAMS.md), [push](Docs/design/08-PUSH.md)
and [looks](Docs/design/09-LOOKS.md). How people use a terminal, and what SpectaShell does for
each, is in [Docs/USERS.md](Docs/USERS.md); the user help, which the website's manual is made from,
in [Docs/help](Docs/help/contents.md).

## The repository

| Directory | What | Language |
|---|---|---|
| `engine/` | A submodule, [kennss/spectashell-keeper](https://github.com/kennss/spectashell-keeper) (Apache 2.0): the emulator, the keeper and its protocol ([KEEPER.md](engine/Docs/KEEPER.md)), shell integration, telnet | Go |
| `core/` | The app layer's Go: its messages, SSH, SFTP, forwarding, the keeper's commands on a host, its C interface | Go |
| `relay/` | The push relay, between hosts and Apple's push service | Go |
| `client/TerminalKit/` | The terminal's views, renderer, fonts, themes, find, links | Swift |
| `client/sdTermKit/` | The layout, the host book, snippets, triggers, iCloud sync, clouds, help, push | Swift |
| `client/sdTerm/` | The Mac, iPad and iPhone app (XcodeGen, `client/project.yml`) | Swift |
| `scripts/` | Builds, checks, code generation, releases, the website's manual | Shell, Python |
| `Docs/` | The design, the user help, the website's privacy and support pages | Markdown |

## Building

The Go parts and the Swift packages build and test on any Mac with Xcode, Go 1.26 or later and
[buf](https://buf.build); [AGENTS.md](AGENTS.md) says how to build and test each part, and the
conventions the code keeps.

```sh
git clone --recurse-submodules https://github.com/kennss/spectashell.git
cd spectashell
scripts/check.sh            # the protobuf files, generated code, Go vet and tests, licences
scripts/check.sh --client   # and the Swift packages' tests, the Mac app's tests, the iOS build (signed: below)
```

The app itself is signed for Calida Lab's team (`DEVELOPMENT_TEAM` and the `ai.calidalab` bundle
identifiers in `client/project.yml`). To run a build of your own, set your team and identifiers
there; iCloud sync and notifications then need an iCloud container and a push setup of your own.

## Contributing

Issues are welcome: a bug, with what you did, what you expected and what happened, or something
you would like it to do. A security issue goes privately, as the engine's
[SECURITY.md](https://github.com/kennss/spectashell-keeper/blob/main/SECURITY.md) says. Pull
requests here are read as proposals: a change they show is written here anew, with credit, so the
app can go out on the App Store as well as under the GPL ([CONTRIBUTING.md](CONTRIBUTING.md)).

## Licence

SpectaShell is free software under the GNU General Public License, version 3 ([LICENSE](LICENSE)).
Copyright 2026 Calida Lab. The engine and the keeper (`engine/`,
[kennss/spectashell-keeper](https://github.com/kennss/spectashell-keeper)) are under the Apache
License 2.0, in their own repository. Every dependency is under a permissive licence
([01-DESIGN.md](Docs/design/01-DESIGN.md) §8.1), and the app shows each with its text under
Settings → Licences.
