# Sync — iCloud, and hosts from elsewhere

> Author: Kennt Kim · Created: 2026-10-30 · Last updated: 2026-11-27
>
> Part of SpectaShell's design, [01-DESIGN.md](01-DESIGN.md) §6, moved out of it on 2026-10-30 as
> it was; each decision keeps its date. Sections of other documents are named with them
> (`01-DESIGN.md §3.2`); a bare `§2` is this document's.

## 1. Syncing through iCloud

**The host book, snippets, triggers and trusted host keys follow the user through iCloud** (Kennt,
2026-10-23): a host added on the Mac is on the iPhone, ready to open.

| Synced | Stays on the device |
|---|---|
| Hosts: name, address, port, user, jump, kind, colour, group, what each was seen to be (system, platform, operating system), whether a keeper may be put there | The device key, which cannot leave its Secure Enclave |
| Groups: name, colour, the host to go through | Passwords and passphrases: never stored anywhere |
| Snippets and triggers; saved port forwards; the file manager's favourite folders (03-FILES.md §2) | The Mac's `~/.ssh/config` and `~/.ssh` keys: the Mac's files, read there, never uploaded |
| Cloud inventories (§2): provider, name, group, login user, regions, machines removed; their machines as hosts | Cloud credentials: in the Keychain, never in CloudKit; through iCloud Keychain to the other devices only with the cloud's On All Devices on, else this device's alone |
| Trusted host keys (public; once one device has checked a host, the others need not ask), with when and where each was trusted | Settings — the text size above all, as screens differ — windows and tabs |
| The terminal's looks (09-LOOKS.md §6, Kennt 2026-10-31): fonts and themes imported, and the font, theme, Automatic pair, ligatures, line spacing and minimum contrast chosen, field by field, where every device can load them | A Mac's installed font chosen, unless taken to every device |
| Each device's public keys, its login key and listing key, and its seal key while it receives notifications from hosts; which devices are approved; the keys taken off the hosts | |
| Notifications from hosts (08-PUSH.md §3): the user's rules, and the host keys written on hosts for each receiving device | Push's management key, the seal key's private half |
| | History (a command line can hold a token), refused keys, where the device key was put |

- **CloudKit's private database through `CKSyncEngine`**, one record per host, snippet, trigger and
  host key, so an edit on one device and another on a second device merge record by record. *Turned
  down:* iCloud key-value storage — simpler, but a whole value is replaced on conflict (two hosts
  added on two devices at once would lose one) and it holds 1 MB. `CKSyncEngine` has known traps,
  written down from SpectaBooks: no `Task {}` from its delegate callbacks, and a device closed
  mid-upload catches up only when told to fetch.
- **A changed host key is still refused on every device.** A synced key is trusted as if this device
  had trusted it, and a host presenting a different one is refused as before (02-CONNECTIONS.md §2);
  the user forgets the old key on purpose, and that forgetting syncs too.
- **Each device logs in with its own key.** A host learns a new device's key by one password login
  from that device (02-CONNECTIONS.md §2), or from another of the user's devices that logs in
  there (the next point).
- **A device that logs in to a host lets the user's other devices in there, host by host, when the
  user says: Who May Log In… on a host of no team's** (Kennt, 2026-11-27). The host book syncs, so
  a host added on the Mac is on the iPhone, and Running lists its shells by the listing keys; but
  a cloud server's password login is usually off, so the iPhone could not log in there to put its
  own key on, and every login was refused — CalidaLab's droplet, reached from the Mac with its own
  `~/.ssh` key, held the iPhone's listing key and no login key of any iPad or iPhone. Who May Log
  In… lists the user's other devices approved for the keys they publish now, each on or off the
  host as the host says by its key (`OwnDevicesOnHost`, `sshc.DeviceKeys`), and puts on the
  device's own line ("SpectaShell on iPhone-13", the line Add Key writes) or takes off every line
  holding its key. A device waiting for approval is shown, not offered; no revoked key goes on, nor
  anything on a team's host someone else shares or from a device whose own keys are revoked, the
  core refusing whatever the app asks; this device's own keys never come off. A pane whose host
  took none of its ways in, its device key among them, says so and where to let the device in
  (`DeviceKeyRefused`), with Copy Public Key. *Turned down:* putting every approved device's login
  key on each host a device logs in to with a key, as listing keys go on (Kennt: the door opened
  too wide) — approving a device, which gives it only the listing of its shells, would give it a
  shell on every host at once, unseen; and the hosts' files would change behind the user's back.
- **A lost or sold device is taken off every host from another: Keys, Your Other Devices, Remove
  from Every Host…** (Kennt, 2026-10-27, after two reviews that day). Each device publishes its
  public keys in a record of its own (`Device`, `device-` and a SHA-256 of the device's id), written
  by it alone: its login key, whose private half stays in its Secure Enclave, and its listing key
  (02-CONNECTIONS.md §3). The other devices list it on Keys with both keys' fingerprints and where
  it stands. Remove from Every Host… is asked first — the question says to erase the device in Find
  My and remove it from the Apple Account, which the app cannot do — then checked with Face ID,
  Touch ID or the device's password. Each of the device's keys becomes a `RevokedKey` record
  (`revoked-` and a SHA-256 of the key), so no device puts its listing key on a host from then on,
  and the device logs in to each host of the book one after another and takes off every
  authorized_keys line holding either key (the core's RemoveKeys, `sshc/removekeys.go`, which keeps
  this device's own two keys and reads the file back to check). Hosts go one at a time because each
  may ask for Face ID or a password, and a dozen questions at once would be answered unread. Each
  host's outcome stays on the sheet — taken off, not there, or why not — and Try Again goes to the
  hosts it could not be done on. A team's hosts are tried too: the lines there are the user's own
  devices', in an account the user logs in to. *Why every host:* where a device put its key stays on
  that device (the table above), so no other device knows where the lost one's key went; trying a
  host the key is not on costs one login, and the host says so. *Turned down:* syncing where each
  device put its key, which would tell every device which hosts each one reaches and still miss a
  key put on by hand. *Evidence:* until then no device could tell which line on a host was
  another's, and Keys showed this device alone (the review of 2026-10-27).
- **Every login takes the revoked keys off the host it logs in to, on every device** (a review of
  2026-10-27). The core is told the revoked keys (`SetRevokedKeys`) at launch and at each change,
  and at each login — with a key or a password — takes off every line holding one (`takeOffRevoked`,
  each set once per host in a run), and over the logins already open when the list changes. A host
  that was off or failed when the device was taken off, or added since, loses its keys at the next
  login of any of the user's devices. A team's host someone else shares is the one place the core
  changes a teammate's account by itself (07-TEAMS.md §1): taking a key off lets no one in. A
  revoked key goes on no host, whoever's list still holds it, and while one of this device's own
  keys is revoked the core puts no key on any host, its own or another's. A line is found by its key
  alone, never by its comment (`TestARevokedKeyComesOffAHostAtALoginATeamsToo`,
  `TestARevokedListingKeyGoesOnNoHost`). *Turned down:* finding lines by their comment too (the
  review asked for it): every iPad is "iPad" to an app, and two of them once took each other's
  shells for their own (2026-10-25), so a line found by its comment may be another device's, and
  taking it off locks that device out.
- **A device taken off cannot give itself back: it makes new keys, and an approved device approves
  them** (Kennt, 2026-10-27). What is revoked is keys, not a device: a revoked key never goes on a
  host again, under whatever device id it comes back — the app installed again keeps its Keychain
  keys, and until 2026-11-27 made a new id. The device taken off says so on
  its Keys page, with who took it off and when; Make New Keys… (Face ID) writes over its old keys in
  the Keychain, which is the end of a Secure Enclave key, whose wrapped blob was the only way to it
  (`KeychainIdentityStore.replace`), tells the core the new ones (`SetDeviceKeys`), and the device
  waits for approval; each host learns the new device key at its next password login. *Evidence:*
  the first build had the device give itself back (Use This Device Again), so whoever held it
  unlocked, or its iCloud account, could undo the removal; and the removal was a field of the
  device's own record, which a rename on the device written after it put back to not taken off — the
  later record won. Approvals and revoked keys are records of their own now, never changed, only
  added.
- **A device's listing key goes on hosts only once an approved device approves it** (Kennt,
  2026-10-27). A new device waits; an approved device's Keys page shows it with Approve…, asked and
  checked with Face ID, which writes a `DeviceApproval` (`approval-` and a SHA-256 of the device and
  its listing key) for the listing key it publishes, so keys made anew wait again. Only an approved
  device approves another or takes one off the hosts. The first device of all — no device was ever
  approved, and iCloud was read whole in the run — approves itself and every device already in the
  book, whose listing keys went on hosts before approvals were kept, so nothing changes for them;
  two devices reading an empty zone at once both do, harmlessly. A waiting device with no approved
  device at hand — the one that could approve it was the one lost — may Start Over… (Face ID): every
  other device's keys are revoked, and it is approved. Someone signed in to the user's Apple Account
  gains nothing by it: the user's devices, revoked, put no key anywhere, so no one puts the
  stranger's key on a host, and each of them says on its Keys page that it was taken off and from
  which device. *Why:* until then a device signed in to the user's iCloud by anyone had its listing
  key put on every host by the user's own devices, and read the shells' names and last lines there.
  *The records hold what the app wrote:* records in sdTerm's container are written only by apps
  signed with its team's profile, and no CloudKit web services token is ever made for it, so a rule
  the app keeps is a rule of the records. *Cost:* a new device needs one approval from another,
  once.
- **A device is its keys: its id lives in the Keychain beside them, an approval follows its listing
  key under any id, and a device drops its former selves' records** (Kennt, 2026-11-27). The id was
  in the app's defaults, which an app deleted and installed again loses while its Keychain keeps the
  keys, so the device came back as a second record with the same keys under a new id. *Evidence:*
  the Mac's book held the iPad Pro (M5) twice, the same keys under two ids, approved under the old
  one and waiting under the new, and Who May Log In… listed it both offered and not offered. Now
  the id is a Keychain item of the identity's service (`device-id`, ThisDeviceOnly, never
  synchronized; Identity's `DeviceID`), taken from the defaults once on a device updated from a
  build before; `standing(of:)` finds an approval by the listing key alone, since only the device
  holding a key can publish it and sign with it; and a device, as it writes its record and as
  records come from iCloud, deletes every other record publishing one of its keys
  (`dropFormerSelves`), and its member keys in teams the same way (`publishOwnKeys`). Only the
  device itself drops them, as only it writes its record. A team host's line put on for the former
  id stays until the team's owner takes it off in Who May Log In…, where it is listed as no longer
  one of the member's devices.
- **The Mac, distributed directly, needs a Developer ID provisioning profile** for CloudKit, which
  Apple's capability table lists for Developer ID apps; the same profile lets the Mac use the
  data-protection keychain, which SiliconDesk's Mac app could not without one
  (`DeviceIdentity.swift`). To be confirmed with a signed build in M4.

*Built in M4 (2026-10-23)*: sdTermKit's `Sync` (`SyncedItem.swift`, `SyncLedger.swift`,
`CloudSync.swift`) and the app's `AppSync.swift`. Snippets became one more kind of record in phase 2
of the round-3 screens (`snippet-<uuid>`), and a trusted key's record grew `trusted` and `device`
(04-APP.md §1); triggers will be another. Verified the same day between the Mac and the iPad Pro
(2nd generation), development environment: the iPad's hosts, choices and trusted keys reached the
Mac at its launch by the read of the whole zone; a host added on the Mac appeared on the iPad, and
its deletion followed.

- **One zone, `sdTerm`, one record per thing, named the same on every device** — and a zone per
  group shared with a team, whose records are named the same (07-TEAMS.md §1). A host is
  `host-<uuid>`; a choice of keeping shells on a host and a trusted key are `keep-` and `key-` and a
  SHA-256 of what they are about, since `[nas]:2222` or a key cannot be a record's name. A key's
  name is made from its host and key together, so a key trusted on two devices is one record, never
  changed, only added or deleted.
- **A ledger, not a list of changes.** The device keeps what iCloud last held (each record's item
  and system fields, `sync.plist`, 0600); whatever differs from it is sent. An edit made while sync
  was off, a key the core trusted, a send cut short by a crash: all are found by the same
  comparison, and nothing is sent twice.
- **A record an earlier build read is read again by a build that knows more of its fields**
  (2026-10-25). The ledger keeps, with each record, which fields it was read with
  (`SyncedItem.schema`, raised whenever a record gains a field), and the read of the whole zone
  takes a record again when its change tag is known but its fields were not. *Evidence:* the M5
  iPad, still on the build before clouds, took the Mac's change to CalidaLab without its cloud
  machine; the next build, reading the zone, saw the change tag it knew and left the record — so the
  field stayed out, and the next change made there would have cleared it on every device. A list
  field is also left out of a record when the list is empty: CloudKit refused to make the first
  cloud's `regions` from an empty list ("cannot use an empty list to initialize a new field").
- **A new record type or field reaches the production environment by hand.** Development builds make
  them as they are first saved; the App Store and TestFlight builds use the production schema, which
  only CloudKit Console's Deploy Schema Changes fills. Before a TestFlight build after 2026-10-25
  that means the `Device`, `DeviceApproval`, `RevokedKey` and `CloudInventory` record types and the
  Host record's `platform`, `os` and `cloud…` fields. `Device` was `ListingKey` in development
  builds until 2026-10-27, renamed when it gained the login key, before anything was deployed. After
  2026-10-31, the `Looks`, `Theme` and `Font` record types (09-LOOKS.md §6), `Font`'s `file` an
  asset. On 2026-11-01, before the first deployment, the development schema was compared
  with every field `SyncedItem.record(on:)` writes (`cktool export-schema`): `RevokedKey`, `Theme`
  and `Font` were missing, and twenty-six fields — the Host's tile colour, kind, console and
  `through` fields, a snippet's `hosts`, a cloud's `regions` and `removed`, twelve of `Looks` —
  because no development build had yet saved a record with them. They were added by `cktool
  import-schema`, typed as the code writes them (a Bool as INT64, a Double as DOUBLE, a list as
  LIST<STRING>, `themeFile` unindexed as the whole theme's JSON), and the comparison found none
  missing; the schema was then deployed. The retired `ListingKey` type goes to production with it,
  unused: removing it from development would have meant resetting the environment the devices sync
  in.
- **Only a kind of record named as taken out is deleted from iCloud; any other this build cannot
  read is left alone** (2026-10-27). A ledger an earlier build kept still holds the `ListingKey`
  records, and its items are read as one: a single kind this build did not know made the whole file
  unreadable, so the device lost its engine state, sent everything again, and the old records stayed
  in iCloud with no build left to delete them. The kinds taken out are named
  (`SyncedItem.retiredKinds`: `ListingKey`); one is deleted wherever it is found — an entry of the
  ledger, a record fetched or read with the zone — kept by its name until the server has none
  (`SyncLedger.retired`), and a team's record the server will not let this device delete is left
  there. Any other entry or record this build cannot read may be a later build's, on a device run on
  an earlier build again: the entry is dropped from the ledger and the record left in iCloud
  (`SyncTests.anEntryOfAKindThisBuildDoesNotKnowIsLeftInICloud`,
  `aRecordOfAKindThisBuildDoesNotKnowIsLeftAloneAndOneTakenOutIsDeleted`). *Evidence:* the first fix
  deleted every entry it could not read, which would have deleted a later build's records on every
  device (the review of 2026-10-27).
- **Of two devices' changes to one host, the later wins** (`modified`, set where the user made the
  change). A deletion here wins over a change there; a deletion there wins unless this device
  changed the host since it last synced. Two hosts added at once on two devices are both kept, in
  the order they were created (`created`).
- **The whole zone is read at launch, at Sync Now, and on coming forward after 5 minutes.**
  `CKSyncEngine.fetchChanges()` does nothing unless a push told the engine its database moved:
  SpectaKool's Mac, closed while its iPad sent, never fetched in four launches (2026-10-08, "no
  zone IDs needing to be fetched"). sdTerm's zone is a few dozen small records, so reading it and
  weighing each against the ledger is cheap, and a record saved or heard of while the read was under
  way is left out. Pushes are registered for (the Mac's delegate, iOS's `AppDelegate`) and fetched
  as they come.
- **A team about to be acted on is read whole first: its page opened, Who May Log In… for one of
  its hosts** (2026-10-27, `CloudSync.read`). A push can come minutes late: a teammate renamed a
  team's host, the M5 iPad had it at once, and the running Mac 4 min 12 s later — APNs held
  CloudKit's low-priority push for the Mac (apsd's log: the push's server time 11:23:17, received
  at 11:27:29), and the app fetched within a second of it. That morning a member's new key reached
  the running Mac only after a relaunch. The app cannot hurry a push, so where a team's latest
  state matters — letting a member's key in, seeing who a team is shared with — that team's zone is
  read from iCloud as the page opens, and what arrives shows in place. *Turned down:* reading every
  zone on a timer while the app runs, which spends the network and battery for changes no one is
  looking at.
- **The trusted keys stay the core's file.** The core sends its list after Ready, after the user
  trusts a key, and as the answer to the app's TrustHostKeys and ForgetHostKey, each answer naming
  its request. A key from another device counts as trusted from the moment the app sends it until
  the core's answer to that request: a list the core read before it would otherwise look like the
  key forgotten here, and its record would be deleted everywhere. The lists go out in the order they
  were read (`keysMu`). Nothing syncs before the core's first list, which an empty one would read as
  every key forgotten.
- **No iCloud without the container in the signature.** `CKContainer(identifier:)` raises
  otherwise, and a build can lack it unnoticed: the first builds with iCloud were signed with the
  wildcard profile and no entitlements, on the Mac and the iPad alike (2026-10-23), because
  XcodeGen writes each entitlements file from `entitlements.properties` in `project.yml` and had
  overwritten the hand-written files with empty ones. The entitlements are in `project.yml` now,
  and with them `xcodebuild -allowProvisioningUpdates` made each app its own profile with the
  container. `AppSync.isEntitled` reads the running app's entitlements on the Mac and the embedded
  profile on the iPad and iPhone (a build from the App Store or TestFlight has none and always has
  the container); Settings says when a build is not signed for iCloud.

## 2. Hosts from elsewhere: ssh config files and clouds

New Host carries a menu beside it, as Termius's does (Kennt, 2026-10-25): New Group, Import from SSH
Config, and the clouds — DigitalOcean and AWS; Azure later. Everything it adds is an ordinary host
in the book, so Running, the listing keys, the logos, groups and their Through work for it
unchanged.

**Import copies hosts of an ssh config file into the book, resolved.** On the Mac the list is
`~/.ssh/config`'s, already read (02-CONNECTIONS.md §2); on the iPad and iPhone, which have none, it
is a file the user picks, read by the core's parser (`ListHosts.path`). Each host is copied with
what ssh would take for it — its HostName, User, Port and ProxyJump — not its alias, since the alias
means nothing on a device without the file. A host already in the book (the same address, user and
port) is shown as added and not copied again, and a config host copied into the book leaves the
Mac's "From ~/.ssh/config" section, so it is not shown twice. IdentityFile is not copied: the device
key logs in on every device (02-CONNECTIONS.md §2). *Turned down:* Termius's CSV — Termius imports
one but documents no export to it (2026-10-25); its command-line tool writes an ssh config, which
Import reads.

**A cloud is an inventory in the book, and its machines are hosts with ids of their own making**
(Kennt, 2026-10-25). An inventory (`CloudInventory`: provider, name, its group, the login user,
public or private addresses, AWS's regions, machines the user removed) syncs like a group. Listing
it gives the provider's machines; each becomes a host whose id is made from the inventory's and the
machine's (a SHA-256 of both, as a UUID), so two devices listing the same account make the same
hosts, and a sync of the one meets the other as the same record. A listing changes only what it
differs on, keeping `modified`: the address (a machine stopped and started gets a new one), the name
while the user has not renamed it, and the system when nothing better is known; what the user set —
label, user, kind, colour, group — stays. A machine no longer listed is removed, with its forwards
and favourites. A host the user removes is remembered in the inventory and not listed again, since
it would come back at the next listing. Removing the inventory removes its hosts, its group and its
credentials.

**A machine whose address is a host the user already keeps adopts that host** (2026-10-25). Adding
DigitalOcean made a second card, "ubuntu-s-2vcpu-…", beside the Mac's "CalidaLab", which is that
droplet. The adopted host keeps its id, name, user and group (one in no group joins the cloud's),
and is the user's: a machine gone, or the inventory removed, lets go of it — it stays, no longer a
cloud's — where a host the listing made is removed. A host is found by its machine before its made
id, an adopted one first, so a host adopted on one device and made on another before they synced are
one host after the next listing.

**The credentials live in the Keychain, and sync through iCloud Keychain** (Kennt, 2026-10-25: for a
read-only token). One generic-password item per inventory (service `ai.calidalab.sdterm.cloud`, the
inventory's id), synchronizable, in the data-protection keychain on the Mac too, which its
provisioning profile allows (`8677QL77VJ.ai.calidalab.sdterm`, the iPad's application identifier as
well, so both reach the same items). They never enter the core: the listing is Swift's, over
URLSession, and a token never crosses the boundary (01-DESIGN.md §4.2) or reaches the host book or
CloudKit. A device without them (iCloud Keychain off) shows the inventory's hosts as synced and says
it cannot list. Neither provider can say what a token may do — DigitalOcean has no endpoint that
lists a token's scopes — so the sheet asks for a read-only one and says how to make it
(DigitalOcean: custom scopes, `droplet:read`; AWS: an IAM user allowed `ec2:DescribeRegions`,
`ec2:DescribeInstances` and `ec2:DescribeImages`). *Turned down:* probing a token with a write that
must fail, which would show in the account's audit log as an attempt to change it.

**No SDK: each provider is a few REST calls.** DigitalOcean: `GET /v2/droplets`, a page of 200 after
another. AWS: EC2's Query API, `DescribeRegions`, then `DescribeInstances` in each region (pages by
NextToken) and `DescribeImages` for the images in use, signed with Signature Version 4 written here
(CryptoKit's HMAC-SHA256) and checked against the AWS signing test suite. *Turned down:* the AWS SDK
for Go, whose EC2 package alone would add tens of megabytes to SDCore, and would put the credentials
in the core.

**What a machine is follows from what the provider says.** Its system's logo from DigitalOcean's
image distribution, or the name of AWS's image (`ubuntu/…`, `al2023-ami-…`, `debian-…`); its login
user from the inventory, else the provider's custom: root on DigitalOcean, and on AWS the image's —
ubuntu, ec2-user, admin for Debian, rocky, fedora. Its address is the public one, else the private
one, or the private one always when the inventory says so (reached through the group's Through).
Terminated machines are left out; stopped ones are listed, without an address until they run. Each
device with the credentials lists when the Hosts page shows and its last listing is five minutes
old, and when asked (Refresh in the group).
