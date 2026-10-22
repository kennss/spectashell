# The keeper protocol

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-10-23
>
> Status: **version 1, forever.** It only grows: any later build must talk to a keeper an earlier
> build started. Code: `engine/keeper/protocol.go` (the format), `keeper.go` (the keeper),
> `client.go` (a client).

A keeper is a small process that holds one program on a pseudo-terminal, keeps its recent output,
and serves one client at a time over a Unix socket, so the program outlives whoever started it: an
app that quits or updates, a session that is replaced, a connection that drops (Docs/DESIGN.md §5).
This is the terminal engine's protocol, not any application's; sdTerm and SiliconDesk speak it
(SiliconDesk's host defined it, `host/internal/keeper`, 2026-10-14).

## 1. Starting a keeper

The client runs the keeper program (`sdterm-keeper keep`) in a session of its own (`setsid`), so
it is in no client's process group, writes a configuration to its standard input as JSON and closes
it:

| Key | Meaning |
|---|---|
| `socket` | Where it listens: `<folder>/<keeper id>.sock` |
| `keeper_id` | Its id: 16 hexadecimal characters in sdTerm (a socket's path is at most 104 bytes on macOS) |
| `path`, `argv`, `dir`, `env` | The program: what is executed, its arguments (`argv[0]` may be `-zsh`), its folder, its whole environment |
| `columns`, `rows` | The terminal's size; 0 is 80 × 24 |
| `meta` | What it remembers for the next client (§3) |
| `build` | *(sdTerm, 2026-10-23)* The keeper program's build, for its description |

It answers one line on standard output — `ready`, or `error: <reason>` — then points its standard
streams at `/dev/null`. The socket is mode 0600, in a folder that must be the user's own (§5).

## 2. Frames

Every frame is a 4-byte big-endian length (of what follows), a 1-byte type and the payload, at most
1 MiB; output and input longer than that are split. A type a side does not know is skipped, a JSON
key it does not know is ignored, and nothing that exists changes meaning.

| Type | Direction | Payload |
|---|---|---|
| 1 Hello | keeper → client | JSON: `version` (1), `keeper_id`, `pid` (the program's), `columns`, `rows`, `started` (Unix seconds), `meta`, `exited` |
| 2 Output | keeper → client | The program's output |
| 3 ReplayEnd | keeper → client | None: the kept output ends here, live output follows |
| 4 Exit | keeper → client | JSON: `code` (-1 for a signal), `signal` (`SIGHUP`) |
| 5 TakenOver | keeper → client | *(sdTerm, 2026-10-23)* None: another client connected and this connection closes next |
| 10 Input | client → keeper | Bytes for the program's input |
| 11 Resize | client → keeper | Columns and rows, 2 bytes each, big-endian |
| 12 Meta | client → keeper | JSON: what to remember (§3) |
| 13 Hangup | client → keeper | None: the program's process group gets `SIGHUP`, and the keeper ends |
| 14 Stop | client → keeper | None: `SIGTERM` to the program's whole process group, `SIGKILL` 10 seconds later, until it is empty; then the keeper ends |

Each connection gets, in order: Hello; the kept output — first the sequences that put back the modes
the program set in output no longer kept, then the last 1 MiB of output from a clean place (the
first escape or newline, so no tail of a sequence is shown as text) — then ReplayEnd; Exit, if the
program has ended; then live output.

**A new connection takes the keeper over.** The keeper sends the connection it had TakenOver, closes
it, and serves the new one. A client from before TakenOver skips the frame and sees its connection
end. Connecting to look at a keeper therefore takes it from whoever held it: clients list keepers
from their descriptions (§4), never by connecting.

## 3. Meta

What a keeper remembers for the next client, and describes itself with:

| Key | Meaning |
|---|---|
| `owner` | The application that started it (`sdTerm`) |
| `persist` | It outlives its client by design (a terminal the user did not close) |
| `title`, `directory` | The last title and folder the client saw (the keeper does not parse output) |
| `restoration_id` | The client's name for the terminal's window, to put it back in the same place |
| `server` | SiliconDesk's: the port and token of a web app's server the keeper holds instead of a terminal |

## 4. Descriptions

*(sdTerm, 2026-10-23.)* Each keeper writes `<keeper id>.json` beside its socket, mode 0600, when it
starts, when its meta changes and when its program ends, and removes it when it ends. It is written
to a temporary name and renamed, so a reader never sees half of one.

| Key | Meaning |
|---|---|
| `version`, `keeper_id`, `pid`, `started`, `meta`, `exited` | As in Hello |
| `keeper_pid` | The keeper's own process: a description whose keeper is gone is stale, and a reader removes it with its socket |
| `build` | The keeper program's build |

A keeper touches its socket, its description and the two folders above them every hour, so that
age-based cleaning of `/tmp` (systemd-tmpfiles) never removes them while it runs.

## 5. Where keepers live

| System | Folder | Why |
|---|---|---|
| Linux | `/tmp/<name>-<uid>/keepers` | tmux's place. Not `$XDG_RUNTIME_DIR`, which logind deletes when the user's last login ends unless lingering is on (off by default on Ubuntu) |
| macOS | `~/Library/Application Support/<app>/keepers` | macOS's `tmp_cleaner` deletes regular files in `/tmp` untouched for 3 days — a description is one — and `$TMPDIR` is a per-user folder for an app yet unset in an SSH login |

The folder and the one above it are created 0700 and checked with `lstat` before use: a real
directory, not a symbolic link, owned by the user, with no group or other permission. On a shared
server another user could create the folder first, or a link in its place; then no keeper starts
and the client says why. An environment variable the application names (`SDTERM_RUNTIME_DIR` for
sdTerm) can name another folder.

## 6. How a keeper ends

After Hangup; after Stop; or 24 hours after its program ended with no client connected. A client
that only disconnects never ends it, so the next client can still show the program's exit.

## 7. History

| Date | Change |
|---|---|
| 2026-10-14 | Version 1, in SiliconDesk: Hello, Output, ReplayEnd, Exit, Input, Resize, Meta, Hangup |
| 2026-10-15 | `restoration_id` in Meta |
| 2026-10-19 | Stop, and `server` in Meta (SiliconDesk's web apps) |
| 2026-10-23 | sdTerm: TakenOver, descriptions, `build`, the folders' times refreshed |
