# Push — a notification to a device that is away

> Author: Kennt Kim · Created: 2026-10-30 · Last updated: 2026-11-20
>
> Status: **built: the relay deployed, the keeper's side and the app's; the model made a messenger's
> the same day** (§2, §11: one switch per device, every host, one set of rules). Decided with Kennt
> on 2026-10-30: a relay of Calida Lab's, on SnowChat's droplet but apart from SnowChat, reusing
> what SnowChat's push does ("길 1로 간다"; "중계서버는 snowchat 서버에 같이 설치"), after a way through iCloud
> alone was set aside — it needs a device of the user's awake and connected to the host, so an agent
> on a Linux box would reach no one while the Mac is off. Reviewed the same day by three reviewers —
> security, the keeper and the app, the relay and APNs — and again by a fourth, and revised each
> time (§11). Part of SpectaShell's design, [01-DESIGN.md](01-DESIGN.md); sections of other
> documents are named with them (`02-CONNECTIONS.md §4`); a bare `§2` is this document's. It
> replaces the rule that push stays out of scope (02-CONNECTIONS.md §4) and starts from
> SiliconDesk's unbuilt proposal (`SiliconDesk/Docs/PUSH-RELAY.md`, 2026-10-19), parts of which
> SnowChat's code has since outgrown.

## 1. The problem

A program in a kept shell tells the user it needs them — Claude Code asking for permission or a
question, a run that finished, a program's own notification, a long command that ended — and
Attention makes that a mark and a system notification (04-APP.md §5). It reaches the user only while
the app runs: iOS suspends SpectaShell soon after it leaves the screen, and nothing more is heard
until it is opened again. The case that matters most — an agent on a GPU box, the iPhone in a
pocket, the Mac off — is the one where nothing arrives.

iOS wakes an app for a notification only through Apple's Push Notification service (APNs), which
takes requests only from the holder of the app's push key, and that key cannot be on the user's
hosts. So a service of Calida Lab's, the relay, stands between a host and APNs.

## 2. Principles

**A messenger's model: each host is a conversation, every device of the user's is in it** (Kennt,
2026-10-30: "각 서버가 대화방이라고 생각하면 되잖아"). Every host with a keeper sends — the user's own
Mac among them — to every device of the user's that turned notifications on — the Mac among them —
by one set of rules, the user's, chosen in Settings ▸ Notifications and synced (§3.3). Nothing is
turned on host by host: a device that reaches a host writes there what every receiving device needs
(§3.2). Off by default: a user with no device receiving has no file on any host, and a host with
none connects to nothing new.

**A keeper still listens on no port.** What is added is an outbound HTTPS request to the relay, from
a host where notifications are on, when there is something to say and no device is looking.

**The relay cannot read a notification, and does not know a host's name.** Each is sealed on the
host to the receiving device's seal key (§3.1), and opened on the device; the relay
passes the sealed bytes to APNs and drops them. What a notification says about its host is the
device's own record, never the host's word (§6). What the relay does know, it must route by: which
opaque host keys belong to which device — so how many hosts a device has — and when and how often
each key sends. It sees each request's address, as any server does, and writes none down (§7.3).
The security page says exactly this, no more and no less.

**APNs directly; no third-party push service** (Firebase, Expo, OneSignal): each would be another
company seeing every device's token and every notification's timing.

**One sender per notification.** While the user is at a device, Attention posts it; once every
device is away, the keeper pushes it; never both (§4.3).

**The relay will be published** (Apache 2.0, as the engine is, 01-DESIGN.md §3.2). Since APNs keys
belong to the team that signs the app, a relay of one's own serves only a build of one's own; for
the App Store app the relay's address in a host's file is there for Calida Lab's own staging and
production (§9).

## 3. Turning it on

### 3.1 The device and the relay

**The device registers once, and proves it holds its APNs token.** It sends its APNs token, its
environment — sandbox for a build signed for development, production for TestFlight, ad hoc and
the App Store, read from the build's configuration, as an App Store build carries no profile to read
it from — and the public halves of two signing keys of its own (Ed25519, CryptoKit's
`Curve25519.Signing`; Go's `crypto/ed25519`):

- **the management key**, kept in this device's keychain only (`ThisDeviceOnly`), which signs every
  later request about the registration: refresh, add or remove a host's key, withdraw;
- **the withdrawal key**, synced through iCloud Keychain, which can do one thing — withdraw the
  registration — so another of the user's devices can for a lost one (§8). Whoever takes over the
  iCloud account can only turn notifications off, never enrol a sender. Like a cloud's credentials
  (06-SYNC.md §2), it is a secret that leaves the device it was made on, and only to the user's own
  iCloud Keychain.

The relay answers with a `device_id` (random, naming nothing) and sends the device a silent push
(`content-available`, `apns-push-type: background`, priority 5) holding a challenge; the app returns
the challenge signed with its management key, and only then is the registration active. The push
proves the token is the app's own, of the right environment and topic — a token registered in the
wrong environment fails here, visibly, instead of failing silently later. A token is unique per
topic at the relay: registering it again, which only its holder can complete, replaces the older
registration, so a reinstall does not leave two.

**A device that receives publishes a seal key.** Turning Notify This Device on also makes an X25519
key pair, the device's seal key: its private half in the keychain group the extension shares (§6),
this device only; its public half in the device's own record in the host book (`UserDevice`,
06-SYNC.md §1), which only that device writes. A record with a seal key says "this device
receives"; turning it off empties it. Any other device of the user's can then write a host's file
for it (§3.2) without the device being there. The first design made a seal key per device per host,
so that nothing on two hosts tied them to one device; but the device's login key is already the
same line in both hosts' authorized_keys, so a key per host hid nothing from whoever administers
both, and it would have needed the receiving device at every host.

**The topic is the relay's, never the device's word.** The relay sends to `ai.calidalab.sdterm`
alone, from its configuration. The team key could sign for SnowChat's topic too; a relay that took
the topic from a request would let anyone push to SnowChat's users. The key itself is made limited
to that topic (§7.2), so Apple enforces it as well.

### 3.2 A host

**Whichever device reaches a host writes it for every device that receives.** When a device opens a
shell on a host whose shells are kept — or, on the Mac, starts a local shell — and the user has a
device receiving, it makes sure the host holds a file for each receiving device of the book, as it
puts the approved devices' listing keys there (02-CONNECTIONS.md §3): the iPhone that never logged
in to the GPU box is notified by it once the Mac has been there. A file that is already what it
should be is not written again; a file of a device of the book that no longer receives, or is no
longer in the book, is removed. A file whose tag is no device of the book's — a teammate's on a
shared login — is left alone.

- **The hosts**: the user's own hosts, those of the personal zone; never a team's host (07-TEAMS.md
  §1), whose login may be another person's.
- **The Mac's own shells**: the Mac writes the files for the machine it is when the book holds
  exactly one saved host seen to be this machine with this Mac's user (`SavedHost.machine`, the
  core's digest of the machine id) — the host other devices open its shells by. Without one, no
  other device could open those shells from a notification, and none is written.

**The key a host signs with is made on the host, and never leaves it.** The app runs a command of
the keeper program over the user's own SSH login, as it runs the program's other commands
(`keeperssh`) — on the Mac's own machine, the app's bundled program, directly:

```text
spectashell-keeper push add        (the JSON below on stdin; prints the public key)
spectashell-keeper push remove <device tag>
spectashell-keeper push list
```

`add` makes an Ed25519 key pair — or keeps the one the file has, unless asked for a new one
(`new_key`, below) — writes the file below with the private half, and prints the public half
(`engine/host/push`, `cli.go`). The file:

```text
~/.local/share/spectashell-push/<device tag>.json    (0600; folder 0700; lstat-checked, O_NOFOLLOW)
{
  "version": 1,
  "relay": "https://push.calidalab.ai",
  "key_id": "…",
  "sign_key": "<the Ed25519 private key, made here>",
  "seal_key": "<the receiving device's X25519 public key>",
  "host_ref": "<the saved host's id, the same on every device>",
  "owners": ["<client_id>", …],
  "events": { "blocked": true, "done": true, "notify": true, "command_seconds": 60,
              "when_looking": "hold" }
}
```

**The receiving device gives the host's key to the relay itself.** Only its management key, which
never leaves it (§3.1), can add a key to its registration. So the device that wrote the file records
what it learned in the book — a host key record (`PushHostKey`: the receiving device, the saved
host, `key_id`, the public key; written by the writer, one record per `key_id`, never changed) — and
the receiving device, told by iCloud's own push that the book changed (06-SYNC.md §1), adds every
key recorded for it that its registration lacks (`PUT /v1/devices/{device_id}/keys/{key_id}`, signed
with the management key; `key_id` is a hash of the public key, so adding it again changes nothing)
and keeps the key's host in its own table for the extension (§6). Until it has, the relay answers
that host 404 and the host tries again a minute later, then less often (§5.1): a device whose
registration was still being proven gives its key within a minute or two (the Mac, 2026-10-30, whose
first notification had waited an hour). The record carries public keys only.

- **Its folder is not the keeper program's.** The program's installer removes every folder under
  `~/.local/share/spectashell` but `current` and the builds in use (`core/internal/install`,
  `removeOld`), and builds already on devices do so; a `push` folder there would go with the next
  update. Nor the keepers' folder: on Linux that is under `/tmp` (KEEPER.md §5), which a reboot
  empties. The same path serves a Mac host.
- **One file per device per machine**, named by the device's tag (the hex of the first 16 bytes
  of the SHA-256 of its `client_id`, `PushWire.deviceTag`): a machine saved under two names
  (Running's one machine under two saved hosts, 04-APP.md §1) gets one, written under the name of
  whichever was reached last.
- **No identifier of the device is on the host** but its tag, which is not its `client_id`, and its
  seal key, which a host administrator could match across hosts as they can its login key.
  Nothing in a request ties two hosts to one device for whoever sees them (Cloudflare, §7.3): each
  host signs with a key of its own, and a sealed payload's encapsulated key is new each time.
- **`host_ref`** names the host on every device (a saved host's id syncs, 06-SYNC.md §1); the keeper
  seals it into every notification so a tap finds the host (§6). The device never takes the host's
  word for which host it is: it shows its own record of the `key_id` that signed (§6).
- **`owners`**: the user's own devices' `client_id`s. On a host shared with a team (07-TEAMS.md §1)
  only shells those devices started notify (the keeper's `started_by`), and only those devices'
  presence keeps a push back (§4.2); a teammate watching does not silence the owner.
- **`events`** are the user's rules (§3.3); the app writes the file again when they change, as each
  host is next reached.
- **A home folder shared by several machines** (NFS on a cluster) gives each the same file: each
  machine then notifies under one name, the one last written.

**A key the relay will never take again is replaced, not kept** (2026-10-31). A device takes a
host's key off the relay when the book no longer records it (`PushDevice.follow`), and the relay
keeps the key's tombstone and refuses it for good (§5.1: `409 key_taken`). If the records come back
— a book that lost them for a while — the device cannot give the key again, the host's next push is
answered 410 and the host deletes the file, while every device's records still say the file is
current, so nothing writes it again: that host never notifies that device again, and nothing says
so. Now a key refused as taken is dropped from the device's own table and its record from the book
(`PushDevice.onDeadKeys`), and a receiver with no record on a host has its file written with a new
key (`push add` with `new_key`; `PushHostFiles.plan`'s `newKey`), whichever device reaches the host
next — the Mac at once for its own machine. A file whose settings changed still keeps its key, so
the relay is asked nothing then. *Evidence:* on 2026-10-31 the iPhone's book was replaced with a
demo one for filming the website and restored; the iPhone took the Mac's key off, and from 12:17
the Mac never pushed to the iPhone, while a Linux host, which had not pushed meanwhile, still did
(`PushTests.aKeyTheRelayWillNotTakeAgainHasItsFileWrittenWithANewKey`).
*Turned down:* the device asking each host which files it has (`push list`) when it reaches it —
a command over the user's login on every reach, which may ask for Face ID, for a case the relay
already tells.

### 3.3 The rules

**One set of rules, the user's, for every host and every device** (Kennt, 2026-10-30: "서버마다
설정하는것도 복잡하고 그냥 SShell 전체에 적용"). Settings ▸ Notifications holds them, on every
device, and they sync (a record of the book's, the later change winning):

| Rule | Choices | Default |
|---|---|---|
| Needs You — a permission, a question, a sign-in | on, off | on |
| Finished — a program's run ended | on, off | on |
| From Programs — a program's own notification | on, off | on |
| A Command Ends | after 10 s, 20 s, 1 min, 5 min, never | after 1 min |
| While I'm Using SpectaShell | Hold Them, Notify Anyway | Hold Them |
| The Mac Is Away | When Locked or Asleep, or also after 5, 15 or 30 minutes without input | 15 minutes |

The same rules say what Attention posts while the user is at a device (04-APP.md §5): one list of
what is announced, wherever it is announced. A Command Ends was Settings ▸ Shell's Notify When a
Command Ends, one per device; it moved here. Beside the rules, each device has its own switch,
Notify This Device (§3.1), which is not synced: a device may be the one that stays quiet.

## 4. What a keeper sends, and when

### 4.1 What it notices

**The keeper's own emulator says it, as it happens.** Today the keeper samples its program's OSC
7501 status every 2 seconds for its description and keeps no clock, so it cannot time a command
(`engine/keeper` builds its screen with no `Now`). Its screen gains `Now`, and the callbacks the
app's emulator has — a status changing, a command finishing, a program's notification (OSC 9, 777,
99) — and a push is due on:

- a status becoming `blocked` (with `permission`, `question` or `auth`) or `done`;
- a program's own notification;
- a command ending (OSC 133) that ran at least `command_seconds`, its start the shell's mark of it,
  or, for fish, which sends none, its prompt's end. Unlike Attention, a command whose length is not
  known is not announced: with a clock in the keeper every length is known.

`error` is not one, as it is not Attention's; the two keep one list (04-APP.md §5). A bell never is.

### 4.2 Nothing while a device is looking

**A device in front holds a lease.** A connection — holding the keyboard or watching — counts as a
device looking only while it holds an unexpired lease, a new client-to-keeper frame:

```text
Front  (type 17)   { "for": 90 }     sent on connecting, and every 30 seconds while in front
                   { "for": 0 }      sent on going away
```

A connection that never sent one — an earlier build, `spectashell-keeper attach` — is not looking: a
push may then repeat what that client shows, never be lost. A keeper of an earlier build skips the
frame (KEEPER.md §2) and pushes nothing. A lease, not a flag: iOS can suspend the app before a last
frame leaves, and a phone that lost its network keeps its socket open on the host for hours, sshd
noticing nothing; a lease simply runs out.

- **The iPhone and iPad** send `for: 0` to every keeper of every host when the last scene goes to
  the background (`AppModel.wentAway`), inside a background task, and a lease again on
  `becameActive`; a connection made again sends one as it connects.
- **The Mac**, never suspended, would otherwise hold its keepers' pushes back for good. It sends
  `for: 0` when the screen locks, the screen saver starts, the display or the Mac sleeps, or — as
  The Mac Is Away says (§3.3), 15 minutes by default — no input came for that long, and a lease
  again on the first input after them. Locking, the screen saver and sleep are sure signs of being
  away; no input alone is not — watching an agent's output without touching anything for five
  minutes is common — so its wait is long. Whether the app is in front, or its windows are
  minimized, does not matter: at the Mac, Attention tells the user (Kennt asked, 2026-10-30, and
  kept it).
- Only `owners`' connections count (§3.2).

**What comes while a device looks is held, not dropped** (While I'm Using SpectaShell: Hold Them,
§3.3). A `blocked` or `done` that comes while an owner looks is kept, the latest of each kind, for
up to an hour (`apns-expiration`, §5.2); the keeper looks again every 5 seconds while it keeps one,
and once no owner looks it pushes it — if its program still says the same: a `blocked` answered at
the Mac meanwhile, or a `done` whose program went back to work, is dropped. So an agent that began
waiting while the user was at the Mac reaches the phone when they lock it and leave. A program's
notification and a command's end are moments, seen where they happened: dropped while an owner
looks. With Notify Anyway, no lease keeps a push back; a device whose pane is in view still shows
nothing (§4.3).

### 4.3 One sender

**The app stops posting what the keeper will push.** After it sends `for: 0` to a keeper that pushes
(its description says `push: true`, §4.5), while a device of the user's receives, Attention keeps
that pane's marks and notices but posts no system notification for it; the push will — to this
device too, the Mac as the iPhone. For every other
pane it posts as before. A push that arrives while its pane is in view is not shown (`willPresent`
returns nothing for it), and looking at a pane removes its delivered notifications, pushed or local.
Local notifications get an identifier per keeper, as pushes have a collapse id, so one replaces the
other rather than sitting beside it. The extension cannot drop a push (that needs Apple's filtering
entitlement), so the sender is where duplicates are prevented.

### 4.4 Bursts and failures

**Bursts become one; `blocked` never waits.** Per keeper, at most one push per 10 seconds; what
comes meanwhile replaces the text held, which goes when the interval ends — except `blocked`, which
goes at once, as Attention's rule is. A keeper's pushes share a collapse id (§5.2), so the lock
screen shows its latest.

**A push that cannot go now goes later, the latest only.** The relay answering 429 with
`Retry-After`, or 503, or not answering within 10 seconds: the keeper keeps the latest notification
of each kind and tries again after the time asked, or with backoff up to 10 minutes, then drops it.
A late `blocked` still matters; a `done` an hour old does not (`apns-expiration`, §5.2).

**What has passed is not sent late.** Just before sending, first or again, the keeper looks again:
a `blocked` that is no longer its program's status — answered at the Mac meanwhile — is dropped, as
is a `done` whose program went back to work, and a push while a device now holds a lease is held or
dropped as §4.2 says. Otherwise a permission given at the Mac would arrive on the iPhone minutes
later as still waiting. One already delivered is removed by the app once it learns the wait passed
— when it comes forward and its pane or Running's listing says so — from the Notification Center and
the lock screen (`Attention.waitPassed`, 2026-10-31); until the app is opened it stays. A later step
may set that right too: a `passive` notification (no sound, no lit screen) with the same collapse
id, replacing "needs your permission" with "answered"; a background push to remove it is rationed
by iOS and not sure to run.

**Sending never holds the shell back.** It runs on its own goroutine, never under the lock the
output is written under, with HTTPS only, no redirects, a 10-second timeout, the system's
certificates and `HTTPS_PROXY` honoured.

**The host's clock is corrected by the relay's.** Every answer of the relay carries its time; the
keeper program keeps the difference from its own and uses the corrected time both for a request's
`ts` and for the sealed `at` (§4.5). Without a difference known yet — the first push after the
keeper starts — it asks the relay's time first (`GET /v1/time`). A host whose clock is an hour off
is common (a NAS, a board without a clock battery, a VM after a suspend); uncorrected, the device
would drop every one of its notifications as stale (§6), and the relay refuse every request. The
relay does not stamp the time itself: the device's freshness check is what stops a relay replaying
old notifications, and a relay's stamp would void it.

**A relay that lies about the time gains nothing.** Told a time a day ahead, a host would seal
notifications dated tomorrow, which a relay could keep and send any time that day, and which would
make every honest one after them look older than the last shown (§6). So the device also drops a
notification dated more than 5 minutes after its own clock: a relay that misstates the time can
then only stop the host's notifications, which it always could.

### 4.5 What is sealed and sent

**Sealed**, padded to 512 bytes so its size does not tell the state or the program:

```json
{ "v": 1, "host_ref": "…", "keeper": "<keeper id>", "shell": "aurora",
  "program": "Claude Code", "state": "blocked", "kind": "permission",
  "text": "…", "at": 1793342805 }
```

`shell` is the shell's title, or, when a client left it none, what runs in it (`python3`, `claude`).
`text` is a program's own words where there are any (its notification), cut to 180 bytes with
control and bidirectional-override characters removed; the device writes the title and the state
itself (§6) and shows `text` only as the program's. It is sealed with HPKE (RFC 9180, base mode:
DHKEM(X25519, HKDF-SHA256), HKDF-SHA256, ChaCha20-Poly1305) to the host's `seal_key`, with `info` =
`"SpectaShell push v1"` ‖ `key_id`, so a sealed payload cannot be passed off as another key's — Go's
`crypto/hpke` (`NewSender`, Go 1.26) on the host, CryptoKit's `HPKE` (iOS 17 and later) on the
device. The sealed bytes are the 32-byte encapsulated key followed by the ciphertext.

**Sent** to the relay:

```text
POST /v1/push
X-Push-Key: <key_id>    X-Push-Time: 1793342805    X-Push-Nonce: <16 random bytes>
X-Push-Signature: Ed25519 over "SpectaShell push v1" ‖ method ‖ path ‖ time ‖ nonce ‖ the raw body
{ "key_id": "…",
  "tag": "<HMAC-SHA256 of the keeper id, under a key derived from sign_key with HKDF>",
  "urgent": true | false, "interruption": "time-sensitive" | "active" | "passive",
  "sealed": "<base64>" }
```

Each part of what is signed is followed by NUL; the time and the nonce are headers, so a `GET` or a
`DELETE`, with no body, is bound to its moment as a `POST` is; the key id is a header too, so the
relay checks the signature before it reads the body (`engine/host/pushwire`, which the relay
imports, so the two never differ, and which brings nothing of the keeper with it). `urgent` is true
for `blocked`, `done` and a program's notification, false for a command's end; `interruption` is
`time-sensitive` for `blocked` alone, `passive` for the later step that replaces a passed one
(§4.4), `active` otherwise — the relay cannot tell `blocked` from `urgent`, and does not need to.

**Its description says it can push.** The keeper's description (KEEPER.md §4) and its Hello gain
`push: true` — the Hello's reaches the app in Opened's `keeper_pushes` as it attaches — so the app
knows which shells will notify — a shell started by an earlier build never will, and the
host's settings say so — and which panes it must leave to the keeper (§4.3).

**Where the code is** (built 2026-10-30). The wire — what is signed, sealed and sent — is
`engine/host/pushwire`, which the relay imports too. Sending and the `push` commands are the keeper
program's (`engine/host/push`, which may name SpectaShell, 01-DESIGN.md §3.2): its sender is the
observer it gives its keeper (`keeper.MainObserved`). The keeper itself (`engine/keeper`,
`observe.go`) gains the screen's clock and callbacks — a status, a command's end, a program's
notification, each handed to the observer without blocking the output — the Front frame and a view
the observer asks before each send (who is looking, the status now, who started the shell), so
`engine/keeper` imports nothing of `engine/host`. The relay's address comes from
the host's file: the public engine names no server of Calida Lab's.

## 5. The relay

### 5.1 Its API

Every request but the time's and the health's is signed — by a host's key (`/v1/push`) or the
device's management or withdrawal key (the rest) — as §4.5 says: over `"SpectaShell push v1"` ‖
method ‖ path ‖ time ‖ nonce ‖ the raw body, each part but the body followed by NUL, with the time
(`X-Push-Time`) within 5 minutes of the relay's and a nonce (`X-Push-Nonce`) not seen in that window
(`engine/host/pushwire`, `SigningBytes`; `relay/server.go`, `read`). The signature is checked on the
raw bytes before the body is parsed, and a body with an unknown or repeated key is refused. A time
from before the relay started is refused too, since the seen nonces live in its memory. Errors are
JSON with a stable `code`, and every answer carries the relay's time (`X-Push-Server-Time`).

| Request | Signed by | Does |
|---|---|---|
| `POST /v1/devices` | the new management key | Registers a token; sends the challenge; returns `device_id` |
| `POST /v1/devices/{id}/activate` | management | Returns the challenge; makes it active |
| `PUT /v1/devices/{id}` | management | Refreshes the token and the last-seen time |
| `GET /v1/devices/{id}` | management | Says whether it is active, and its hosts' `key_id`s |
| `PUT /v1/devices/{id}/keys/{key_id}` | management | Adds a host's public key (idempotent); 409 `key_taken` for a key with a tombstone or another device's (§3.2) |
| `DELETE /v1/devices/{id}/keys/{key_id}` | management | Removes it, leaving a tombstone |
| `DELETE /v1/devices/{id}` | management or withdrawal | Withdraws it with its keys, leaving tombstones |
| `POST /v1/push` | a host's key | Sends a notification |
| `GET /v1/time` | nothing | Says the relay's time, for a host's clock (§4.4) |
| `GET /health` | nothing | 200, or 503 when APNs last refused the key or the store cannot be written (§7.4) |

**To a keeper**, `/v1/push` answers: 202 sent; 404 a `key_id` it does not know — the keeper keeps
its file, since a relay that lost its store must not make every host forget (§7.1), and tries again
after as long as the key has been unknown — a minute at first, an hour at most — for 7 days; then it
stops sending with that file and marks it, and the app, which asks the relay about the host's key
whenever it reaches the host (`GET /v1/devices/{id}`), registers it again — otherwise a host the
user never returns to would ask every hour for months; 410 a `key_id` with a tombstone — removed by
the device, or by APNs's answer — and only then the keeper deletes its file; 429 with `Retry-After`;
503 to try again later. Every answer, and `GET /v1/time`, which needs no signature, carries the
relay's time (§4.4).

### 5.2 To APNs

**It checks, forwards and forgets.** For `/v1/push` it finds the key, checks the signature, the time
and the nonce, applies the limits (§5.3), and sends, answering the keeper only when APNs has (within
its 10 seconds):

```json
{ "aps": { "alert": { "title-loc-key": "PUSH_TITLE", "loc-key": "PUSH_BODY" },
           "mutable-content": 1, "sound": "default", "thread-id": "<per key>",
           "interruption-level": "time-sensitive", "relevance-score": 1.0 },
  "k": "<key_id>", "s": "<sealed>" }
```

- `k` is added by the relay from the key that signed, so the device knows which host sent it no
  matter what the sealed part claims (§6).
- `apns-topic: ai.calidalab.sdterm` from its configuration; `apns-push-type: alert`; `apns-priority`
  10 when `urgent`, else 5; `apns-expiration` one hour; `apns-collapse-id` the hex of
  SHA-256(`key_id` ‖ `tag`) — 64 characters, APNs's limit, and a host can collapse only its own.
- `interruption-level: time-sensitive` and a relevance of 1.0 for `blocked` only (a permission
  request should come through a Focus; the user can turn that off per app); `active` and 0.5
  otherwise. It needs the Time Sensitive Notifications capability on the app.
- The fallback text is localized from the app's strings (`loc-key`): "SpectaShell — A shell needs
  you".
- A `sealed` longer than 3 KB of base64 is refused (413) before APNs: the whole payload must stay
  under its 4 KiB, and a notification is about 700 bytes.

**APNs's answers, each where it belongs:**

| Answer | Means | The relay |
|---|---|---|
| 200 | Sent | 202 to the keeper |
| 410 `Unregistered` (and `ExpiredToken`) | The app is gone from the device | If the token was not registered again after the answer's time: withdraws the device, tombstones its keys |
| 400 `DeviceTokenNotForTopic` | Not this app's token | Withdraws the device |
| 400 `BadDeviceToken` | Usually the wrong environment | Marks the device broken (`GET` says so; the app registers again); no deletion |
| 400 `BadCollapseId`, `PayloadTooLarge`, `BadExpirationDate`, `TopicDisallowed`, `MissingTopic` | The relay's own fault | Alerts (§7.4); deletes nothing |
| 403 `ExpiredProviderToken` | The JWT is old | A new JWT, made once (one refresh at a time) and never sooner than 20 minutes after the last |
| 403 `InvalidProviderToken` | The key is revoked, or its id or team wrong, or the clock off | Alerts at once: every push fails |
| 429 `TooManyRequests` | Too many to this device | 429 to the keeper |
| 500, 503, a GOAWAY | Apple's trouble | Retried with backoff (streams above GOAWAY's last one again) |

**The connections**: one HTTP/2 connection per environment (sandbox, production), kept with pings
and reconnected; a timeout per request; at most as many streams as the server allows (one until the
first request is authenticated); a JWT (ES256) shared by both and remade every 50 minutes; drained
on shutdown. The droplet keeps its clock with NTP, since APNs refuses a JWT whose `iat` is off.

### 5.3 Limits

Per host key, 20 pushes a minute with a burst of 10; per device, 60 a minute and 600 an hour; above
either, a `blocked` push still goes, up to 5 a minute per key, so a runaway loop on one host neither
floods the phone nor starves another host's permission request. Over a limit: 429 with
`Retry-After`. Registration: 30 an hour per IPv4 address or IPv6 /64, counted in memory for the
hour and never written. Adding a host's key is not counted: it is signed by a registration already
proven.

### 5.4 Expiry

A registration the device has neither refreshed nor opened a notification of for 180 days is
withdrawn. The app refreshes it when it starts and its APNs token is known (a token can change after
a restore or a reinstall) and when a notification is opened; APNs's 410 removes an app that is gone
sooner.

## 6. On the device

**A Notification Service Extension opens it** — a target of its own,
`ai.calidalab.sdterm.notifications`, linking CryptoKit and Foundation alone (never the core: an
extension has about 24 MB and 30 seconds) — on the iPhone and iPad, and on the Mac, whose extension
is a target of its own (`ai.calidalab.sdterm.mac-notifications`), sandboxed as every Mac extension
is. It reads `k`, finds the host of that key in its own table (`key_id` → saved host, the host's
public key, its name), opens `s` with the device's private seal key, and — unless `at` is more than
an hour before its own clock, more than 5 minutes after it (§4.4), or older than the last shown for
that keeper (one of the same second may follow it), when it leaves the fallback — shows:

- the title from its own record: "GPU Box · aurora";
- the body from the state, in the user's language: "Claude Code needs your permission";
- the program's `text`, when there is one, after it, as the program's words;
- `threadIdentifier` per host, `targetContentIdentifier` the keeper.

If it cannot — a key it no longer has, a payload it cannot open, out of time — the system shows
the fallback. The keys are in an access group the app and the extension share
(`$(AppIdentifierPrefix)ai.calidalab.sdterm.push`), accessible after the first unlock, this device
only: the extension runs while the phone is locked. The app's own items stay in its own group, which
it lists first. The seal key as built is an X25519 key kept there (`PushKeychain.sealKey`). A Secure
Enclave key (P-256, with HPKE's `P256_SHA256_AES_GCM_256`, Go's `DHKEM(ecdh.P256())`) would make it
impossible to copy off the device, if CryptoKit's HPKE takes one on iOS 18; not yet tried.

**A tap opens that shell.** The notification carries the saved host (from the device's table) and
the keeper; the app lists that host and shows the keeper's pane — attaching it, or watching it
(Watch, 07-TEAMS.md §1) when another device holds it, rather than taking it from a Mac in use, as a
Running card would. A keeper gone by then shows the host's Running. The app's notification
delegate answers through its completion handlers, on the main actor: in the async form the system
finished on another thread, and UIKit's assertion ended the app as a tap opened it (the iPhone,
2026-10-30).

**What a push said stays under the bell** (Kennt, 2026-10-30: "푸시 메세지를 보고 들어가도 메세지 본문을 읽을 곳이 없어").
The app hears nothing while it is away, so a pushed notification is the only record of what a
program said; the app takes each into its notices (04-APP.md §5) — when it arrives with the app in
front, when it is tapped, and whenever the app comes forward, from those still in the Notification
Center, each once by its request's identifier — and a notice of a push opens its shell as a tap
does. The iPhone, which had no bell, has one on Hosts and in the terminal's header.

**A wait that has passed is shown so** (Kennt, 2026-10-31). A notice that a program waits for the
user is set against the shell's status as the app learns it — its pane's, or Running's listing,
listed again when the bell opens — and once the program is no longer blocked, has ended or is gone
from its host, the notice stays, faded, as "No longer waiting": the rule the keeper follows when it
does not send a wait late (§4.4). Its foot line names the host only where its title does not.

**What the lock screen shows** is the system's choice: with Show Previews set to When Unlocked, a
locked phone shows "SpectaShell" alone. The help says so (security.md).

**The APNs token** is taken from `didRegisterForRemoteNotificationsWithDeviceToken` (the
application delegate's, on the Mac as on iOS), and registration for remote notifications happens
whenever push is on, not only when iCloud sync is. The Mac's build for development registers in
the sandbox; its Developer ID build, as TestFlight's and the App Store's, in production.

**Where the code is** (built 2026-10-30). The device's side is sdTermKit's `Push`, which links
CryptoKit and Foundation alone so the extension can: the wire (`PushWire`, checked against the
engine's vectors), the relay's requests (`PushRelay`), the keys (`PushKeychain`), what a
notification shows (`PushContent`) and the registration with its hosts (`PushDevice`, tested against
a relay of its tests' own). The book's records — a device's seal key in `UserDevice`, the host key
records and the rules — are the `Hosts` module's (`PushRecords.swift`) and sync as its others do.
The app's `PushModel` hands `PushDevice` the token and the challenge, writes a host's files for the
receiving devices when it is reached (`push` commands through the core), adds the keys recorded for
this device, and opens a tapped notification's shell; Settings ▸ Notifications holds Notify This
Device and the rules. The extension is `sdTerm/Notifications`, one source built for each platform
(`sdTerm-Notifications`, `sdTerm-MacNotifications`). The iPhone and iPad say they went away from
`AppModel.wentAway`, the Mac from `MacPresence`.

**A notification has no actions: tapping it opens the pane, where the answer is given** (Kennt,
2026-11-20). *Why:* an answer from the lock screen is given without what it answers — the diff, the
command, the pane's last lines — and a Yes to the wrong question, a deploy to production or a
command that deletes, cannot be taken back, while opening the pane costs a second. Not the app
deciding for the user, but weighing a mistake that has no bound against a tap. *Turned down:*
answering from the notification, as Moshi does (the Compare page lists it as what a Moshi user
gives up).

**The device keeps what re-enrolling needs.** The host key records in the book hold every host's
public signing key for it, so a relay that lost the registration (§7.1) is given the hosts' keys
again once the new registration is proven, without reaching a host; and a
registration whose challenge did not come within a minute (a silent push iOS did not deliver) is
made again at the next launch rather than left waiting.

## 7. The relay's home and its secrets

Facts from SnowChat's server as it runs (`SnowChat-voip`, commit ad8f103 of 2026-09-04, and the
droplet itself, read 2026-10-30).

### 7.1 Where it runs

**On SnowChat's droplet, as a container of its own behind `push.calidalab.ai`** (Kennt, 2026-10-30).
It shares the machine, nginx and the Cloudflare account; nothing else. Not a route group inside
SnowChat's Node server, which was weighed:

- SnowChat's server is rebuilt and restarted by every SnowChat deploy; the relay would go down with
  each.
- Its routes sit behind SnowChat's user login (a wildcard `authMiddleware` on `/api/v2/*`);
  SpectaShell's devices have no SnowChat account, and a second trust path in a messenger's server
  mixes two products'.
- It would inherit SnowChat's logging of each push's token prefix at info level, kept by journald
  for months, and `CORS_ORIGIN='*'`.

The container is published on `127.0.0.1:3300` only (the droplet's rule: Docker's own iptables
rules would pass a port published on every address straight through ufw). Its store is bbolt
(`go.etcd.io/bbolt`, pure Go, MIT, one file) on a volume of its own — SQLite, first chosen, came as
`modernc.org/sqlite` with 246 packages, among them one under MPL in its C library's tests, for a few
rows per device; bbolt brings `golang.org/x/sys` alone — and seen nonces and rates are in its
memory. The droplet has room: 2 vCPU, 3.9 GB with about 2.4 GB free, 98 GB of disk free.

**It is written in Go**, in this repository (`relay/`, a module of its own): one toolchain with the
engine and the core, `scripts/check.sh` testing it, one static binary (`CGO_ENABLED=0`) in a
`scratch` image with its certificate roots built in (`golang.org/x/crypto/x509roots/fallback`) and
times kept as Unix seconds (no time zone files). What is reused from SnowChat is its droplet, its
nginx and Cloudflare front, the team, and what its `ApnsService.ts` does — an ES256 JWT cached for
50 minutes, one HTTP/2 connection kept — with what it lacks added (§5.2): both environments at once,
timeouts, pings, and the answers acted on (SnowChat's resolves every failure as `false` and keeps
dead tokens).

**The store is backed up every night** by the relay itself — bbolt locks its file to the process
that opened it — into the volume's `backups/`, the last 7 kept, and copied off the droplet: it holds
only
tokens, public keys, hashes and tombstones. Losing it would not make hosts forget (§5.1: an unknown
key is 404, not 410), but every device would have to register again and every host's key be added
again, which the app does when the relay says its registration is unknown — by SSH, host by host, as
each is next reached, telling the user how many hosts still need it.

### 7.2 The APNs key

**A key of its own**, `SpectaShell Push`, in the developer account of the team SnowChat and
SpectaShell share (8677QL77VJ), for both environments; so the relay holds no key of SnowChat's and
either can be revoked alone (made 2026-10-30). The portal offers to limit a key to one topic only
for a key of one environment — for Sandbox & Production it offers Team Scoped alone (seen
2026-10-30) — and both are needed: the builds put on devices for testing are signed for
development and get sandbox tokens, TestFlight and the App Store production ones. So the key is
Team Scoped, as SnowChat's is, and what keeps it to SpectaShell is the relay's own fixed topic
(§3.1); two keys, one per environment, would have taken the team's places in APNs keys, of which
Apple has long allowed few. The `.p8` can be downloaded once: a copy is kept offline, never in a
repository (`.gitignore` refuses `*.p8`). On the droplet it is `/opt/spectashell-push/AuthKey.p8`,
owned by the container's user (65532), mode 0400, mounted read-only; never in an image, the
repository or the environment.

### 7.3 What the path to it sees

- **Cloudflare** ends TLS in front of every calidalab.ai site (the droplet takes 80 and 443 from
  Cloudflare's addresses only, since 2026-10-12). It sees each request: the host's address, the
  time, the size, and the body — a `key_id`, a tag, a signature and sealed bytes of one size.
  Nothing it sees lets it read a notification, send one, or tie two hosts to one device. It can tell
  an urgent push from another by `urgent`, and when the user is away by when pushes come; that is
  inherent, and the help says so. Its bot protection was checked for the zone (2026-10-30): Bot
  Fight Mode and Precursor are off, the managed rulesets and HTTP DDoS protection are on (they stop
  known attacks, not a keeper), and the Browser Integrity Check is on — it refuses requests whose
  headers do not look like a browser's, which a keeper's are not. So the keeper program names
  itself (`User-Agent: spectashell-keeper/<build>`, never Go's default), and `push.calidalab.ai`
  gets a Configuration Rule that turns the check off for that host alone, the zone's other sites
  keeping it.
- **nginx** writes every site's requests, with the visitor's real address, to one shared access log
  kept 14 days, and logs the address with every error. The relay's site has `access_log off`,
  `error_log` at `crit`, and `limit_req_log_level` below it.
- **The relay** knows which opaque host keys are a device's, so how many hosts it has, and when and
  how often each sends; it sees each request's address (Cloudflare passes it on). It writes down no
  request, token, key or address: it counts pushes, APNs's answers by reason and limits reached, per
  hour, without identifiers; a failure it must look into is logged with the first 4 characters of a
  `key_id`, which name no one.
- **Apple** sees what it sees for any push: the device's token, the time, the sealed bytes.

### 7.4 Running it

**Deployed 2026-10-30**: the container `spectashell-push` (11 MB) on `127.0.0.1:3300`, built on the
droplet from the relay's sources (Docker was not running on the Mac), the key `SpectaShell Push`
mounted read-only, the nginx site with its certificate, the Cloudflare rule and DNS record. Checked
from outside: `/health` 200 through Cloudflare; an unsigned push refused by the relay (401), not by
Cloudflare, under the keeper program's name and Go's alike; a registration with a made-up token
answered `BadDeviceToken` by APNs in both environments — the key, the team and the topic accepted;
SnowChat untouched. Its first minute logged scanners' requests in the shared access log through
certbot's port 80 block, which had no `access_log off` until it was given it. Not yet: the nightly
copies sent off the droplet, and the outside monitor and daily push that would alert Kennt.

How it runs:

- `relay/deploy/compose.yml` beside the relay's code; the image built on the Mac (`linux/amd64`)
  and loaded on the droplet (`docker save | ssh calidalab docker load`), as the compose file says —
  the first was built on the droplet, Docker not running on the Mac; `/opt/spectashell-push/` holds
  the compose file, the key and the volume. The container runs as 65532 with a read-only root,
  `cap_drop: ALL`, and its own journald tag `spectashell-push`.
- An nginx site `push.calidalab.ai` (a plain file, as the droplet's others are, kept as
  `relay/deploy/push.calidalab.ai.nginx`) proxying to `127.0.0.1:3300`, with a body limit of
  16 KiB and `limit_req` per client address with a generous burst (one company's hosts share an
  address); a proxied DNS record; a certificate by certbot `--nginx`, which works through
  Cloudflare. `nginx -t` before every reload: the droplet's sites share one nginx.
- `/health` answers 503 when APNs last refused the key or the store cannot be written; the binary's
  `healthcheck` subcommand is the container's check (a `scratch` image has no curl). An outside
  monitor polls it, and a push to Kennt's own device every day says the whole path works; a 403
  `InvalidProviderToken` or a relay fault alerts him at once.

## 8. Turning it off

- **For a device**: Settings ▸ Notifications, Notify This Device off: the app withdraws its
  registration, which tombstones every host's key, and empties the seal key in its device record;
  every device that next reaches a host removes its file there, and a host not reached meanwhile
  deletes it at its next push, answered 410.
- **For every device**: each turned off. No host is turned off alone (§2); a host whose shells are
  no longer kept has no keeper to send.
- **A lost device** (security.md, "A lost device"; 06-SYNC.md §1): Remove from Every Host… withdraws
  the lost device's registration with the withdrawal key it synced, and runs `push remove` for its
  tag on each host as it takes its keys off.
- **The app deleted**: APNs answers 410, and the relay withdraws the registration.

## 9. Open questions

1. **Paid or free** (Kennt, 2026-10-30: decided later; push may go in a subscription with other
   features). The relay costs little — APNs is free, it stores no notification, it runs on a droplet
   already paid for — and its limits (§5.3) already stop abuse, so a price is a product decision,
   not a cost.
2. **Answering from the notification** — Allow and Deny on a permission request, as Moshi has
   (2026-10-30, `getmoshi.app/docs/hooks`). It needs a way back from the device to the keeper, which
   the relay does not have; a next step.
3. **App Attest** on registration, beside the push challenge, so only the genuine app registers.
   Not in the first version: the challenge already proves the token is the app's; added if abuse is
   seen.
4. **A relay of one's own** serves only a build of one's own (§2); the `relay` field is for Calida
   Lab's staging and production until then.

## 10. What changes elsewhere

- **AGENTS.md, Security**: "sdTerm runs no network service of its own" gains its one exception —
  the relay, Calida Lab's, used only by hosts and devices that turned notifications on — and the
  app and the keeper still listen on nothing. "Nothing secret … leaves the device it was made on"
  gains the withdrawal key in iCloud Keychain, beside a cloud's credentials.
- **02-CONNECTIONS.md §4**: push is no longer out of scope; it points here.
- **04-APP.md §5**: Attention leaves to the keeper what it will push (§4.3), and keeps one list of
  what is announced with it (§4.1).
- **KEEPER.md**: the Front frame (§4.2), `push` in descriptions (§4.5).
- **01-DESIGN.md**: this document in the list of parts; the relay's dependencies
  (`go.etcd.io/bbolt`, MIT) in §8.1 — done with the relay's first code (2026-10-30).
- **The help**: security.md's "What SpectaShell connects to" gains the relay, with what it knows (a
  device's APNs token, its hosts' public keys, sealed bytes, their times and sizes) and never knows
  (what a notification says, which host it is, a file), and what Cloudflare sees; keepers.md and
  terminal.md's "When a program wants you" say how to turn it on, and that a shell started before it
  will not notify; the website's security page (section 05, Connections) the same.

## 11. The review, 2026-10-30

Three reviewers read the first draft. What changed because of them:

- **The management secret became two signing keys** (security, relay): a bearer secret crossed
  Cloudflare, the very reason the hosts sign; and adding a host's key had no stated authority, so a
  host turned off could enrol itself again (§3.1).
- **The host's word no longer names the host** (security): every host's file held one device
  identifier and one seal key, so a compromised host could claim to be another, and a tap could not
  tell hosts apart. Now a seal key per host, `key_id` added by the relay, the device's own table,
  no device identifier on hosts (§3.2, §5.2, §6).
- **Registration proves the token** (security, relay): a challenge by push, which also catches the
  wrong environment; a token unique per topic (§3.1).
- **The topic is the relay's** (relay): the team key would otherwise reach SnowChat's users (§3.1).
- **The push folder moved** (keeper): the keeper program's installer deletes unknown folders beside
  its builds (§3.2).
- **The host makes its own signing key** (keeper): a key made on the device and sent away broke the
  rule that secrets stay where they are made (§3.2).
- **The keeper is given a clock and callbacks** (keeper): it could not time a command and sampled
  its status every 2 seconds (§4.1).
- **A lease, not an Away flag** (keeper): a suspended app or a lost network would have held pushes
  back for hours; the Mac, never suspended, would have held them back for good (§4.2).
- **One sender** (keeper): the app would have posted while the keeper pushed (§4.3).
- **A 410 only for what was deleted** (relay): a store lost or mounted wrong would have made every
  host delete its file; and a nightly backup after all (§5.1, §7.1).
- **Nothing dropped on 429** (relay, security): the newest permission request is the one that
  matters; `blocked` has room of its own (§4.4, §5.3).
- **APNs's answers sorted** into a device's and the relay's own, JWT refreshes kept apart, the
  environments both kept (§5.2).
- **nginx's error log holds addresses** after all (security): turned down (§7.3).
- **Smaller corrections**: Go's `crypto/hpke` is from Go 1.26; the collapse id is derived, not the
  signing key reused, and namespaced by the relay; payloads padded; text cleaned; a one-hour
  freshness check on the device; team owners; a machine saved twice; a key limited to the topic and
  owned by the container's user; Cloudflare's bot protection; monitoring that alerts.

A fourth review, of the revised design, the same day:

- **What the relay knows, said exactly** (§2, §7.3): "cannot say where it came from" was more than
  true — it routes by which keys are a device's, so it knows how many hosts and when each sends, and
  it sees addresses it does not write down.
- **A passed `blocked` is not sent late** (§4.4): a retry looks at the status and the leases again
  first.
- **The sealed time is corrected too** (§4.4): only the request's was, so a host an hour off would
  have had every notification dropped as stale.
- **A host stops asking after 7 days of 404** (§5.1).
- **The Mac waits 15 minutes without input**, not 5 (§4.2).
- **A notification from the future is dropped** (§4.4, §6), added after the fourth review: a relay
  that misstated the time could have had a host seal notifications dated a day ahead, to send at
  will and to make the honest ones after them look stale.

**A messenger's model**, the same day, after Kennt tried the first build on his iPhone ("너므
복잡해 이거 누가 쓰냐"; "각 서버가 대화방이라고 생각하면 되잖아"), and looked at Moshi's (an
iOS terminal that pushes agents' events, 2026-10-30: one push to every device on the account, a
device choosing only whether it receives, a hook installed in each agent's settings, its
encryption optional and its server seeing event types and host names):

- **Every host, every device, one set of rules** (§2, §3.3): turning notifications on host by host,
  in a host's menu few would find, and a command's length set on each device, are gone.
- **Any device writes a host's files for every receiving device** (§3.2), so the seal key became one
  per device, published in its record (§3.1), and the receiving device adds the host's key to its
  registration from a record in the book.
- **The Mac receives** (§6), and its own shells send (§3.2): the Mac as a receiver was a later step.
- **What comes while a device looks is held** (§4.2): an agent that began waiting while the user
  was at the Mac reached no one when they left.
- **Kept from before, over Moshi's**: nothing installed in an agent's settings (the keeper reads
  the screen, so every program is covered), the encryption always on, the relay knowing no host's
  name, and no connection held open from a host.
