# Teams — sharing hosts and shells

> Author: Kennt Kim · Created: 2026-10-30 · Last updated: 2026-12-13
>
> Part of SpectaShell's design, [01-DESIGN.md](01-DESIGN.md) §6, moved out of it on 2026-10-30 as
> it was; each decision keeps its date. Sections of other documents are named with them
> (`01-DESIGN.md §3.2`); a bare `§2` is this document's.

## 1. Teams

> Proposed with Kennt, 2026-10-26, and begun the same day (Kennt: "팀구현 시작해"). Built: joining a
> shell to watch and taking its keyboard; a group shared with a team, by invitation, with its
> roles; its members' keys let in host by host, as tagged lines read back from the host, each change
> listed with its fingerprint; no key changed by itself on a team's host someone else shares, nor on
> any host before iCloud is read; this release's rule, said where people decide: a member let in
> may do anything the host's account may. Not yet: a team's snippets, and members on accounts of
> their own (proposed in [TEAM-ACCOUNTS.md](../TEAM-ACCOUNTS.md)).

Termius's Team plan shares a vault of hosts, keys and snippets among its members, each with a role
(Can view, Can edit), and lets them share a terminal live, seeing who is connected to what. Its
members are Termius accounts. sdTerm would offer the same two things, a shared host book and a
shared shell, with no account and no server of its own (AGENTS.md, Security).

**Who someone is comes from their Apple ID; whether they may log in, from the host.** Devices of one
Apple ID are one person; a team is the people a CloudKit share was accepted by. The share names
people and grants nothing on a host: the host's account and its `authorized_keys` decide who logs
in, as without teams. A keeper never sees an Apple ID, so what a client says about who it is stays a
claim, good for showing names, never for letting anyone in.

**A team's owner is named to its members by the share's metadata, not the share.** The share a
member reads names every participant but its owner, whom it leaves with an empty name and no
contact; the share's metadata (`CKShare.Metadata.ownerIdentity`), which the invitation showed and
which a member can fetch again by the share's link at any time, names them, with their Apple ID's
name and address. A member's device fetches it once per team in a run when the owner is unnamed,
and on accepting takes it from the invitation; the book keeps a name once known, so a share read
again before it is does not take it away. The group's line then says "Yongsoo Kim's team", and the
owner's address where iCloud gives no name. *Evidence:* a member's iPad, 2026-10-27: the share's
owner had an empty name and no contact, its metadata's owner "Yongsoo Kim" and his address; the
line said "A team". *Turned down:* the owner writing their own name in the team's zone — a claim,
where iCloud's is known.

**A team's vault is a group, shared whole as a CloudKit zone** (Kennt, 2026-10-26: a group shared,
not a vault switched to). Share… on a group's page makes the group a team's: the group and its hosts
move from the user's own zone to a zone of their own, `team-<group id>`, in the owner's private
database, shared by a `CKShare` of the whole zone; the people it is shared with find it in their
shared database. One `CKSyncEngine` per database follows them, each zone with a ledger of its own,
and the same rules for conflicts as the user's own zone (06-SYNC.md §1). A host moved into the group
joins the team, and moved out leaves it. *Turned down:* a vault the Hosts page switches between, as
Termius's: a second place to look, where a group already names hosts together; and a share per host,
which would ask for an invitation per host.

**A team holds its group and hosts, nothing else for now.** Its hosts' forwards and favourites, the
choice of keeping shells on them, and the snippets that name them stay each user's own. *Changed
from the proposal:* the team's trusted host keys are not shared. A key in the team's zone would be
trusted on every member's device without being checked there, and anyone allowed to change the team
could add a host with a key of their choosing; each device checks a host's key itself, as for one
person's devices it is checked once per account. Snippets for a team come later, with what a team's
snippet may run.

**A group moving zones is a deletion in one and a save in the other.** CloudKit has no move, so the
user's other devices may hear of the two in either order: a host or group of a team removed from the
user's own zone is kept, and a host removed elsewhere no longer takes its forwards, favourites and
snippets' hosts along — the device that removed it removes those too, and their removals sync of
their own (until 2026-10-26 they were removed again on each device that heard of the removal, which
a move would have done to everything of the group's hosts). Ending a team moves its group back to
the user's own zone before its zone is deleted, so nothing of it is lost.

**Invitations go out through the system's share sheet, by email or phone number.** Share… on a
group's page opens the system's sheet on the team's share (`CKShareTransferRepresentation`): the
owner picks people by email address or phone number and sends the link by Messages, Mail or AirDrop,
or copies it; only the people invited can accept it (`specifiedRecipientsOnly`), never anyone
holding the link, and the share is made only when the user picks how to send it. The link opens the
app, which accepts it — the Mac's delegate, and on the iPad and iPhone each scene's delegate
(`userDidAcceptCloudKitShareWith`), which a SwiftUI app has only when it gives one — and the team's
group appears. Once shared, the same button is Manage Sharing…, the sheet on the existing share;
Stop Sharing… ends the team for everyone, and the group stays its owner's; the people it is shared
with have Leave Team…. A member removed, or a team ended, takes the group and its hosts off their
devices. A cloud's group is not shared: its hosts are its account's listing, which a team cannot
make. **An open link is its owner's choice, and is said** (Kennt, 2026-10-26). The system's Copy
Link still offers the owner Allow Anyone with the Link, though the app asks for the people invited
only (seen on the Mac, 2026-10-26); the app leaves that choice to the owner, and while the link is
open the group's page warns them and its card says "link open". *Turned down:* closing an opened
link again by itself, which would undo what its owner chose in the system's own sheet.

**Two roles, CloudKit's own permissions.** The owner chooses, for each person, whether they may
change the group or only view it; the group's page says who it is shared with, or whose team it is
and "view only". A viewer connects to its hosts and opens shells, but changes none of them, adds
none, and moves none in or out — the app does not offer it and the book refuses it
(`HostBook.canEdit`); a change the server refuses anyway is put back as the server has it, since
sent again it would fail for ever. Only the owner deletes the group, which ends the team. A team's
host saved without a user keeps none: each person logs in as their own user, so a first login does
not write one in for everyone. A role is about the group only: what a person may do on a host is the
host account's.

**Keys are never shared: each member logs in with their own device key, let in host by host.**
Termius keeps keys in the team vault; sdTerm keeps 06-SYNC.md §1, where no key or password leaves
the device it was made on. A member's device key reaches a host's `authorized_keys` as any device's
does, by one password login (02-CONNECTIONS.md §2), or through a teammate who logs in there: each
device of someone the team is shared with to edit publishes its public key in the team's zone
(`TeamMemberKey`), and Who May Log In… on a team's host — offered to whoever may change it — shows
each member's device, on or off the host as the host says now, and puts on and takes off what the
user changes, over their own login (`HostKeys`, `sshc.OtherKeys`). A line put on names the team, the
person and the device ("SpectaShell team GPU Lab: Robin Lee on Robin's iPad"), with no options, and
ends in its tags (the next paragraph); the device's own key is never taken off. Removing someone
from a host removes their lines, and no one else's key changes. *Turned down:* a team key, which
every departure would make the whole team replace on every host; and letting keys in by themselves
whenever someone logs in, as listing keys are (02-CONNECTIONS.md §3): a key let in may do anything
the host's account may, so a person decides, host by host.

**Who may log in is read from the host, by the tags of the lines the app put there** (a review of
2026-10-26, Kennt). Every line Who May Log In… puts on ends its comment with
`sdterm-team=<group id> sdterm-member=<iCloud user> sdterm-device=<device id> sdterm-kind=login`
(or `listing`; a key someone sent is member `sent`, device its fingerprint), and `HostKeys` reads
back every line tagged with the team. The sheet shows the host's lines, not the records: a device
replaced, or a key made anew, leaves its line on the host, which the sheet lists and takes off at
the next save; a member who left the team, whose records are gone, is still listed there and goes
unless kept. A member let out goes by member (every line tagged with them, so one put on since the
sheet read the host goes too); a single line by its key, among the team's tagged lines only. Only
lines tagged with the team are ever taken off: never the owner's own keys, a line put on by hand, or
the device's own key, whatever the app asks, and a line to add that is not tagged with the team is
refused by the core. The tags are the comment's last fields and only they: a member names their own
device, so the app takes out of a name whatever would read as a tag, and the core reads tags from
the end. *Evidence:* the first build removed a member by the keys their records held (2026-10-26); a
device replaced or a key made anew left its old line on the host for good, and a member who left
took their records with them. *Turned down:* removing by blob from the records, for that reason;
and a ledger of what was put where, kept in iCloud, which the host's file would contradict as soon
as anyone edited it.

**Every key a save puts on or takes off is listed first, with its fingerprint; a changed key is
marked.** Each device row shows its key's fingerprint (SHA256, as OpenSSH prints it), and the sheet
lists what saving adds and removes, each with its fingerprint, to compare with the one the person's
device shows in Keys. A device whose line on the host holds another key than it publishes now is
marked, with the fingerprint the host holds: saving puts the new key in place of the old, so the
owner checks the person made it anew. A device whose key is on the host in a line not its own (put
on by hand, or as someone else's) is left as it is: adding would change nothing, and taking it off
is not the sheet's to do.

**A team's host someone else shares gets no key by itself** (the same review). On the account of a
host of a team someone else shares, the core offers no device key after a password login and puts on
no listing key, at a login or when more arrive: who may log in there is the owner's to say, in Who
May Log In…. Only the user's own revoked keys come off there by themselves (06-SYNC.md §1). The app
tells the core those hosts (`SetTeamHosts`) at launch, before any terminal opens, and when they
change; the core knows them by route (`sshc.RouteKey`), as it logs in, so the same account reached
by another name — an alias of ~/.ssh/config, a saved host of the user's own — is left alone too.
Until the app has said them whole, every host's keys are left alone (fail closed): a pane restored
at launch that connects first, or a device that has not yet read its teams from iCloud — new to a
team, or started offline — must not write to a teammate's account for not knowing it is one. The
list is whole once iCloud has been read in the run (`catchUp` finished; `SetTeamHosts.complete`), or
at once when nothing syncs (sync off, no iCloud account). While keys wait, the sidebar's device row
says "Keys wait for iCloud" and Settings' iCloud section "Keys on Hosts: Waiting for iCloud". A
device key not offered then is offered at the next login; listing keys held back are judged by the
list when it comes, over the open connections, and judged again as each starts to go on, so a list
that comes meanwhile still keeps one off a teammate's account
(`TestAPaneRestoredBeforeTheTeamsHostsAreKnownPutsNoKey`,
`TestListingKeysHeldBackAreJudgedByTheTeamsHostsWhenTheyCome`). *Turned down:* a flag on each
Destination, which every place that makes one would have to set — a restored pane, the file manager,
Running's listing — and one missed would write to a teammate's account.

**This release trusts a member let in on a host with its whole account** (Kennt, 2026-10-26, after
a review). A member let in logs in as the host's account, so they can do anything it may: read its
`~/.ssh`, reach its keepers' sockets (0600, the account's own), list every kept shell with its last
lines (`spectashell-keeper list`), and watch or take any of them. *Evidence:* on 2026-10-26 a
member's iPad, let in on the GPU box as kennt, watched Kennt's shell and took its keyboard, and
opening its card the usual way takes it over. So the app says it where people decide — the sheet
that shares a group (TeamShareSheet) and Who May Log In… — and hides nothing. *Turned down:* hiding
the owner's shells from members in Running, which would look like a protection and be none. Keeping
members apart takes an account of their own on each host; its design is
[TEAM-ACCOUNTS.md](../TEAM-ACCOUNTS.md), proposed.

**Who published a key is iCloud's to say, not the key's.** A key is offered only when iCloud says
the same user made its record and last changed it (`creatorUserRecordID`,
`lastModifiedUserRecordID`), and that user is in the team now; the record's own fields are never
believed, since anyone allowed to change the team could write another's name, or put their own key
in another's record — whose creator stays the other's. Another key is shown, not offered. A member
who may only view the team cannot write in it, so cannot publish a key: their group page offers Send
My Key…, which sends the key by Messages or Mail, and Who May Log In… takes a key pasted in.

**A member let in gets their listing key too** (Kennt, 2026-10-26: a member's iPad watched Kennt's
shell only while it had a connection to the host). Each member's device publishes its listing key
with its device key, and Who May Log In… puts it on beside it, restricted by the host as every
listing key is (`restrict,command=… list`, 02-CONNECTIONS.md §3; `HostKeys.add_listing`), so the
member's device lists the host's kept shells — and watches one — with no connection of its own. A
member let in before their device published it gets it at the next save, which the sheet then
offers; letting a member out takes every line of theirs off. The app never writes the restriction
itself: the core does, from a plain key, so no line with options reaches a host from a member's
record.

**A second device of the same person takes the shell over; another person joins it.** A shell has
one size. One person looks at one device at a time, so their shell follows the device in their hand
and the one before lets go, as now (02-CONNECTIONS.md §3, KEEPER.md §2). A teammate joins instead:
the keeper serves several connections, one of which holds the keyboard, and the shell has its size;
the others watch, drawn at that size (scaled down or bordered on a smaller screen), and may ask for
the keyboard. *Turned down:* tmux's rule, the smallest attached screen's size for everyone, which
narrows the shell of whoever types to the iPhone that only watches. The same watching serves one
person too: a second device may look at a shell without taking it, a long build followed from the
sofa.

**Joining is a keeper protocol addition, and a client that does not ask to join still takes over.**
Like TakenOver and Size (KEEPER.md, history), it adds to protocol version 1 without changing it: a
client that says nothing of joining behaves as today, and a client from before never meets frames it
does not know.

**A keeper is joined through a second socket, `<id>.join`, not by a frame on the first.** The first
socket takes the keeper over the moment a client connects, before the client has said anything, so a
joiner announcing itself there would already have taken the shell; and a keeper from before would
skip the announcement. A second socket decides at connect, and a keeper from before has none, so
joining it fails before it takes anything (KEEPER.md §2.1). *Turned down:* taking the keeper over at
a connection's first frame instead of at connect, which changes what the first socket means and
still lets a joiner take an earlier keeper.

**A watcher never slows the shell of whoever types.** With one client the keeper wrote under its
lock, so a slow client slowed only itself; a teammate watching over a slow link would then hold the
holder's shell back. Each connection is written from its own queue: the holder still holds the
program back as its socket did, and a watcher that falls 4 MiB behind is closed and joins again with
a replay (`engine/keeper/peer.go`; `TestASlowWatcherDoesNotHoldTheShellBack` writes 12 MB past a
watcher that reads nothing).

**A watcher draws the holder's screen whole.** Its screen keeps the holder's size, which the keeper
sends whenever it changes; the pane scales it down to fit when it is larger, so an iPhone watching a
Mac's 200-column shell sees all of it (TerminalViewCore.fitsScreen), and on the iPad and iPhone it
holds no keyboard while it watches. Its own size is only told to the keeper, for when it takes the
keyboard.

**Watching is reached from what the user already has.** A Running card of a shell kept elsewhere has
Watch in its menu, beside opening it, which takes it; a pane whose shell another device took over
offers Watch beside Take Back. A watching pane says who has the keyboard, with Take Keyboard, and
does not dim. It is saved as watching and joins again at the next launch, and a lost link joins
again too — it never takes the keyboard back by itself, so a teammate holding it keeps it — and
closing it only leaves: its shell is never hung up, also not later by a close made while its link
was lost.

*Built 2026-10-26*, members' keys: `sshc/otherkeys.go` (`OtherKeys`; its tests), the core's
`HostKeys` (`bus/otherkeys.go`; `TestATeammatesKeyGoesOnAHostAndComesOffAndThisDevicesStays`), the
record (`TeamMemberKey`, `SyncedItem.memberKey`), publishing (`AppSync.publishOwnKeys`) and Who May
Log In… (`LetInSheet.swift`). Sharing a group: the zones and their ledgers (`Sync/SyncZone.swift`,
`CloudSync.swift`; `SyncTests`), the book's teams (`Hosts/Teams.swift`; `TeamsTests`), the app's
partition of its items and the invitations (`AppSync.swift`, `ConnectModel.swift`,
`TeamControls.swift`; `TeamsSyncTests`). Joining a shell: the keeper (`engine/keeper/peer.go`,
`keeper.go`, `protocol.go`, `client.go`; `join_test.go`), the relay (`spectashell-keeper join`), the
terminal (`termhost` Watch, Take, OnPresent), the core (`TerminalOpen.join`, `TerminalTake`,
`TerminalPresent`, `keeperssh.Join`; `bus/join_test.go`, on a host and on this Mac), the views
(`TerminalPaneView.watching`), and the app (`TerminalHandle.watching`, `SavedPane.watching`, Watch,
Take Keyboard; `WatchingTests`).

**A teammate can join only a keeper whose socket they may reach.** A keeper's folder is its user's
alone (0700, 02-CONNECTIONS.md §3). A team that logs in to one shared account (`deploy@host`) can
join with nothing more. A team whose members have accounts of their own needs the keeper to let
other users in, which is a design of its own — a socket shared with a Unix group of the team,
checked as strictly as the folder is now — made when such a team asks, and never a socket open to
every user of the host.
