# TEAM-ACCOUNTS — a team's members, each on an account of their own

> Author: Kennt Kim · Created: 2026-10-26 · Last updated: 2026-12-13
>
> Status: proposed, for Kennt's review. Nothing here is built. Decided first, on 2026-10-26: this
> release trusts a member let in on a host with its whole account (07-TEAMS.md §1), and keeping
> members apart is designed here, then reviewed, then built.

## 1. The problem

Who May Log In… (07-TEAMS.md §1) lets a teammate in on a host by putting their device key in the
owner's own `authorized_keys`. They then log in as the owner, and an account cannot tell two people
apart. On 2026-10-26 a member's iPad, let in on the GPU box as kennt, watched Kennt's shell and took
its keyboard; with the same login it could equally read `~/.ssh`, list every kept shell with its
last lines (`spectashell-keeper list`, which can hold a token printed in a terminal), and take any
of them.

What a team wants is narrower:

- Each person works as themselves on a shared host: their own files, shells and history.
- One person shows one shell to another — to watch, or to type in — because they chose to, shell
  by shell, and can stop.
- The owner of a team does not hand anyone their account to make this work.

The keeper and the app already do the second part within one account (joining, KEEPER.md §2.1).
What is missing is doing it across two accounts, and a way for the team to know which account each
member has on a host.

## 2. What is given

- **The host's accounts decide who logs in.** sdTerm runs no service of its own, and reaches a host
  over its SSH login (AGENTS.md, Security). It cannot make accounts or change permissions on a host
  except as the account it logs in with.
- **A keeper is the account's own.** Its sockets are 0600 in a folder 0700, checked with `lstat`
  (KEEPER.md §5): no other account can connect, and a link put in its place is refused. That is
  why joining today needs the same account.
- **Who connects to a Unix socket is the kernel's to say.** `getpeereid(3)` on macOS and the BSDs,
  `SO_PEERCRED` on Linux, give the peer's user id, which a client cannot forge. tmux 3.3 lets other
  users attach this way (`server-access`): an access list of users, each read-only or read-write,
  checked against the peer's id; the socket's file permissions still have to let them connect.
  GNU screen's multiuser mode does the same through a setuid binary.
- **What a client says about itself is a claim.** Who (KEEPER.md §2.1) names a connection for
  showing; it lets no one in (07-TEAMS.md §1).
- **Making an account takes root.** On a NAS (Synology DSM), in a container or on a router, the user
  may not have it, and some systems make accounts their own way.

## 3. Threat model

Separate accounts keep members apart only from each other as ordinary users. They protect nothing
from anyone with root on the host:

- **A member with `sudo` is not kept apart by any of this.** Root reads every account's files and
  keys, attaches to any process (`ptrace`) — a keeper's memory among them — connects to any socket
  whatever its mode, and can become any user, whose id the kernel then reports to a keeper. A team
  that gives a member `sudo` on a host gives them every account there, the owner's included. The
  app cannot tell who holds `sudo` on a host, so Share This Shell… and the host's *Members log in
  as* choice say it in their own words, as the trust note says today's rule.
- **Whoever runs the host** — its administrator, its cloud provider, anyone with its console — is
  the same.
- **A shell shared to type in** is its owner's account while it is held (§5).
- What the design does protect: one member's shells, files and keys from another member who logs in
  as an ordinary user of their own, unless a shell is shared with them — enforced by the kernel's
  file permissions and its peer credentials, not by what a client says.

## 4. Proposal

### 4.1 Each member logs in as their own account

A team's host is saved with no user, and each person already logs in as their own user there
(07-TEAMS.md §1): the first login does not write one in for everyone. A member with an account of
their own on the host lets their device in on it the way any device is let in — one password login,
then the device key (02-CONNECTIONS.md §2) — or through whoever runs the host. Nothing of the
owner's account is touched.

**Which account a member has on a host is published by the member, in the team's zone.** A record
`MemberAccount` (host id, Unix user name), named after the member and the host, is written by the
member's device after its first login there, and believed only as `TeamMemberKey` is: when iCloud
says the same user made and last changed it, and that user is in the team now. The owner's device
uses it to offer a shell to that member (§4.3); it grants nothing on its own, since the keeper
checks the user id the kernel gives (§4.2).

**Who May Log In… stays, for a host whose account is meant to be shared,** and says so (the trust
note of 2026-10-26). A host gets a choice in its team settings, *Members log in as: their own
accounts / this account*, default their own. With their own accounts the sheet is not offered, and
a member's lines left in the owner's `authorized_keys` from before are listed there to take off
(they are tagged, 07-TEAMS.md §1).

### 4.2 A keeper shares one shell with named accounts, checked by the kernel

**A keeper gets a third socket, `<keeper id>.share`, in a folder other accounts may reach, and lets
in only the user ids it was told, as the kernel names them.** The protocol stays version 1: a frame
`Share` from the holder sets the shell's list — user ids, each `watch` or `type` — and an empty list
stops sharing, closing every connection the list no longer allows. A keeper from before has no such
socket, so sharing fails before anything is exposed.

- The folder: `/tmp/<name>-shared-<uid>/` on Linux and `~/Library/Application Support/<app>/shared`
  on macOS (the keepers' places, KEEPER.md §5), mode 0711 — others may reach a socket whose name
  they know, but not list the folder — and checked with `lstat` as the keepers' folder is. The
  socket is 0666; the keeper's check is what keeps people out, as tmux's is.
- On each connection the keeper reads the peer's user id (`getpeereid`, `SO_PEERCRED`) before
  sending anything — Hello, the replay or a description — and closes the connection when the id is
  not on the list. `watch` joins as a watcher (KEEPER.md §2.1); `type` may also Take the keyboard.
- The keeper's own account is always let in, as today; root is not refused, since root can read the
  keeper's memory anyway.
- A watcher sees everything the shell prints, and one who may type can do anything the shell's
  account may for as long as they hold the keyboard. The app says so when a shell is shared (§4.3).

**A member finds what is shared with them in the team's zone.** The owner's device records each
share (`SharedShell`: host, keeper id, socket path, member, right), believed only as the other
records are. The member's `spectashell-keeper list` connects to each recorded socket on the host and
is answered with the shell's description, or closed if it is not let in. A record left behind by a
shell that ended points at nothing and is dropped. *Turned down:* a file naming the socket in the
member's own folder, which the owner's account may not write; and a folder others may list, which
would show every shared shell's name to every account on the host.

### 4.3 In the app

- A kept shell on a team's host gets **Share This Shell…**: the members with an account on that host
  (§4.1), each *Watch* or *Watch and Type*, with what each lets them do said beside it; and **Stop
  Sharing**. Who is watching shows as it does today (Present).
- A member's Running lists their own shells and those shared with them, marked with whose they are;
  Watch and Take Keyboard work on them as on their own, Take only with *Watch and Type*.
- A team member's own shells are never listed to anyone else.

## 5. What it costs and what it does not do

- **It needs an account per member on each host,** which someone with root makes. sdTerm does not
  make accounts (§6, question 1).
- **A shell shared to type in is the owner's account for as long as it is held.** Sharing narrows
  what is exposed to one shell, chosen, and what the kernel says; it does not make typing in
  someone's shell safe.
- **Files are not shared by this.** Two accounts share files the way a host already lets them: a
  group, ACLs, a shared folder. That stays the host's.
- **The socket's name is guessable to anyone who can read the team's records,** which only members
  can; and connecting to it tells an account not let in nothing but that it was refused.

## 6. Questions for Kennt

1. **Who makes the accounts?** Proposed: the host's administrator, by hand, as today; the app shows
   how. Later, possibly, *Make Accounts…* run with `sudo` by an owner who has it — turned down for
   now, since it writes to `/etc` of someone's server from an app.
2. **Does *this account* stay as a choice once members can have their own,** for a NAS or a box
   with one login? Proposed: yes, with the trust note, never the default.
3. **Two rights, *Watch* and *Watch and Type*, or one?** Proposed: two, as tmux's read-only and
   read-write.
4. **Should the owner be told when someone they shared with joins?** Proposed: yes, by Present, as
   watchers are shown today; no notification.

## 7. Tests

- The keeper refuses a connection on its share socket from a user id not on its list, before
  sending anything; lets a `watch` id watch and refuses its Take; lets a `type` id take the
  keyboard; and closes a connection when its id leaves the list. The peer's id comes from the kernel
  in the program, and from a function the tests set, so they run under one account.
- On a real host with two accounts (the GPU box, a second user made for the purpose), a member's
  device watches a shell shared with it, is refused one that is not, and loses one whose sharing
  stopped.
- A keeper from before has no share socket, and sharing it fails without exposing anything.

## 8. Phases

1. Members' own accounts on team hosts: the `MemberAccount` record, the host's *Members log in as*
   choice, Who May Log In… only for *this account*, and the trust note.
2. The keeper's share socket and its checks (KEEPER.md, history), with the tests of §7.
3. Share This Shell…, `SharedShell` records and a member's Running.
