# Achievements — SpectaShell from the first commit to its first TestFlight build

> Author: Kennt Kim · Created: 2026-11-02 · Last updated: 2026-11-02
>
> What was built in the first eleven days, how large it is and how long it took, measured on
> 2026-11-02 at sdTerm `326687a` and the engine's `1591266`. The numbers are a record of that day;
> they are not kept up to date.

## 1. In short

- **Eleven days**, 2026-10-23 to 2026-11-02, with one day off (10-28): from an empty repository to
  a terminal for the Mac, the iPad and the iPhone, made ready for its first TestFlight build
  (0.9.0, build 1).
- **About 107,000 lines** written by hand (blank lines and comments left out), of which about
  27,000 are tests; 20,800 lines of comments beside them.
- **About 118 hours** of work in Claude Code sessions, 12 a day on average.
- **144 commits**: 125 in sdTerm, 19 in the engine's repository.
- **The engine and the keeper published** under Apache 2.0 on 2026-11-02
  ([kennss/spectashell-keeper](https://github.com/kennss/spectashell-keeper)), their Linux binaries
  rebuilt from source to the same bytes as the app ships.

## 2. Size

Counted with cloc 2.08 over the files Git tracks in both repositories. Generated files — the
messages' code, the themes, the fonts, the icons, the device names, the licence list — are left
out: about 27,000 more lines.

| Part | What | Code lines | Of which tests |
|---|---|---:|---:|
| `engine/` | The emulator, the keeper, shell integration, telnet (Go, public) | 17,252 | 5,884 |
| `core/` | The app's Go: SSH, its messages, files, the keeper's commands on hosts | 17,071 | 6,052 |
| `relay/` | The push relay | 1,846 | 423 |
| `client/TerminalKit/` | The terminal's views, renderer, fonts, themes, find | 8,742 | 1,989 |
| `client/sdTermKit/` | Layout, the host book, sync, snippets, triggers, clouds, help, push | 8,337 | 2,497 |
| `client/sdTerm/` | The Mac, iPad and iPhone app | 28,899 | — |
| `client/sdTermTests/`, `client/sdTermUITests/` | The app's tests and device walkthroughs | 6,448 | 6,448 |
| `scripts/` | Builds, code generation, the release, the website | 5,150 | — |
| `Docs/` | The design, the user help, the site's pages | 12,437 | — |
| **Total** | | **106,863** | **about 27,000** |

By language: Swift 49,650 lines, Go 34,372, Markdown 9,509, JavaScript 4,317 (a page's agent and
the site), Python 3,071, HTML 2,130, Protocol Buffers 1,101, shell 1,135.

About 15,000 lines with their tests came from SiliconDesk at the start (01-DESIGN.md §7: the
emulator, the keeper, shell integration, parts of the Mac's views); the other 90,000 or so were
written here.

## 3. Time

| Day | Hours | Commits | What |
|---|---:|---:|---|
| 10-23 | 14.2 | 22 | The design; the engine taken from SiliconDesk; the Mac terminal (M1); SSH, host keys and jumps (M2); keepers on hosts (M3); the iPad app and iCloud sync (M4); SFTP, port forwarding, snippets, triggers |
| 10-24 | 7.5 | 5 | The iPhone (M5); the file manager (M7) |
| 10-25 | 13.5 | 7 | Every device lists every kept shell; hosts from ssh config, DigitalOcean and AWS; two-pane SFTP; a page beside a shell |
| 10-26 | 9.8 | 8 | Agents drive pages; joining a kept shell to watch; teams, shared through CloudKit |
| 10-27 | 10.3 | 22 | Team keys and approvals; how people use a terminal, played on an iPad; the browser pane; Help; telnet |
| 10-28 | 0.3 | 0 | Off |
| 10-29 | 11.9 | 8 | Telnet and serial consoles; desks of panes of tabs; the engine and keeper in their own repository |
| 10-30 | 14.6 | 15 | The design split into a document per part; desks shared between devices; the push relay, designed, built and deployed |
| 10-31 | 14.5 | 6 | Notifications from hosts tried on devices; the terminal's fonts and colours |
| 11-01 | 13.2 | 16 | The icon; the Mac release, notarized; privacy manifests; the website's recordings |
| 11-02 | 8.1 | 16 | Device checks; the iPad's panel and resizes; the OAuth cookie fix; the engine renamed, rebuilt to the same bytes and published; 0.9.0 |
| **Total** | **117.9** | **125** | |

The hours are the time between events in this project's Claude Code transcripts, counting only
gaps of 30 minutes or less, with sessions that ran at once counted once. They measure the agent's
working time; the time Kennt spent on devices, reviewing or deciding outside a session is not in
them. The commits are sdTerm's; the engine's 19 run from 10-29.

## 4. What it does

- **Local shells and SSH to any host** — the host book, ssh config, jump hosts, keyboard-interactive
  logins, host keys, a device key in the Secure Enclave, Add Key — with telnet and serial consoles.
- **Shells kept on hosts** by a keeper the app installs over SSH: they outlive a dropped
  connection, a sleeping device and a quit app; every device lists and opens every kept shell, and
  another device can watch one or take its keyboard.
- **Windows of desks, panes and tabs** on every platform, shared between devices, with files over
  SFTP, port forwarding, a browser pane beside a shell that a coding agent can drive, snippets and
  triggers.
- **Notifications from hosts** through Calida Lab's push relay, sealed so the relay cannot read
  them: a coding agent waiting, a task done, a long command ended.
- **iCloud sync** of hosts, snippets, triggers and trusted host keys; **teams** sharing a host book
  through CloudKit.
- **Its own look**: bundled fonts and themes, the xeyes icon, the user help as the app's Help and
  the website's manual.

## 5. Quality

- **Tests:** the Mac app's 295 Swift tests, TerminalKit's 87, and the Go tests of the engine, the
  core and the relay under the race detector; walkthroughs on real iPads and an iPhone.
- **Debugged from evidence:** a bug is fixed with a test that fails without the fix — on 11-02,
  Command-C's beep, the OAuth login losing its cookies, a resize storm while the iPad's panel
  slides, and old shell scripts that would have marked every prompt twice.
- **Reproducible:** the Linux keepers in the 11-02 app build rebuilt from their commit in a Linux
  container to the same SHA-256.
- **Permissive licences only**, checked by `scripts/check-licences.py`; no real host, address or
  user in the published engine, its whole history checked before it went public.
