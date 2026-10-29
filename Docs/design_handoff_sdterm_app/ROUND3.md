# sdTerm design — round 3

> Answers `ROUND3_REQUESTS.md` (Kennt Kim, 2026-10-23). Section numbers follow that document.
> Builds on `README.md` (round 2), whose layout, sizes and tokens still hold unless this page
> changes them. `Docs/design/01-DESIGN.md` decides behaviour.

Open `design/sdTerm v3.dc.html` in a browser next to `support.js`. The bar at the top picks a section (1–12), a theme and a device.

- **Frame ids:** `<section><letter>`, e.g. `2.1a`. Within a section, letters run in variant order, dark before light: `a` is variant 1 dark, `b` variant 1 light, `c` variant 2 dark, and so on.
- **Interactive frames:** host cards ask their connection questions, ⋯ opens the menus, the sidebar navigates, and sheets close with their buttons.

All screens exist for Mac, iPad landscape, iPad portrait and iPhone, in dark and light, unless a section says otherwise. The components draw every combination from props, so a frame not shown in the overview can be produced by setting them (see "Component props" at the end).

## New tokens

These are added to round 2's `c` (`SdTermApp3.dc.html`, the `Object.assign(c, …)` line).

| Token | Dark | Light | Use |
|---|---|---|---|
| `macTabBar` | `#111215` | `#e4e4e8` | inactive area of the Mac's tab bar (the system draws it; shown for reference) |
| `menuShadow` | `0 12px 36px rgba(0,0,0,.5)` + 0.5 pt white 10% ring | `0 12px 36px rgba(0,0,0,.18)` + 0.5 pt black 10% ring | menus |
| `redSoft` | `red` at 12% | `red` at 8% | error backgrounds |
| `redBd` | `red` at 45% | `red` at 35% | error borders |

Sheet surfaces (`SdTermSheet.dc.html`):

| Use | Dark | Light |
|---|---|---|
| dialog and form card | `#25272b` | `#ffffff` |
| form background | `#1a1b1e` | `#f2f2f6` |
| field | `#2e3035` | `#f0f0f3` |
| segmented track | `#2e3035` | `#e4e4e8` |
| selected segment | `#5d6066` | `#ffffff` |
| nav bar | `#202226` | `#f8f8fa` |

---

## 1. Changes to round 2

### 1.1 The Mac's tabs are the system's window tabs (1.1a–f)

The Mac draws no tab strip of its own. Each tab is an `NSWindowTab`:

- **Title:** an attributed string that starts with the host tile as an image attachment: 14 pt, radius 4, the kind's letter in 8 pt bold mono on the host's tile colour. Then the tab name. Nothing else goes on the left.
- **Accessory view:** the 7 pt status dot. `amber` = waiting, `tint` = running in a keeper, `faint` = idle; no dot for Hosts and SFTP.
- **Hosts** is an ordinary tab: it closes like any other and is not pinned first. The sidebar's Hosts row or ⇧⌘K brings it back.
- **"+"** is the system's New Tab.
- **Right-click a tab (1.1e/f)** for its menu: Rename Tab… ⇧⌘R · Move Tab to New Window · Close Tab ⌘W · Close Other Tabs.

The toolbar above the tabs keeps round 2's title, subtitle, search, "+" (opens New Host) and the right-panel toggle. The iPad keeps its own tab strip.

### 1.2 Running cards (1.2a–h)

The cards sit in a 3-column grid with 62 pt rows and 12 pt gaps, laid out with `grid-auto-flow: dense`.

- **Open here (tall, two rows):** a shell this device has open in a pane. As round 2: a preview strip (flexible height, mono 9.5 pt `termDim`), then the name, host and folder, and the state.
- **Not open here (short, one row):** kept on a host with no pane here, or held by another device. No preview.
  - The program running now ("btop", "bash" at its prompt, "python eval.py").
  - Host · folder · how long it has run.
  - The state on the right: "on Mac" / "on iPhone" (held by another device), "at prompt", or "ended · exit 0" (dot in `faint`).
- **Layout:** two short cards stack beside one tall card, so a mix fills rows evenly.
- **Amber:** only for a shell open here (`amberSoft` background, `amberBd` border, amber dot and state). A card for a shell not open here is never amber.
- **Heading note:** "open here: its screen · elsewhere: what runs in it".
- **iPhone:** keeps the list, at most 4 rows; the state column carries the same words.

### 1.3 Sidebar rows

Every row now has a screen: Hosts, Running, SFTP, Port Forwarding, Snippets, Keys, Known Hosts, History. The trial card shows on iPad and iPhone only.

The device row at the sidebar's foot opens Settings (a sheet on iPad, the Settings window on the Mac). Its second line shows the iCloud state:

- "iCloud · synced 1 min ago"
- "iCloud sync is off"
- "Not signed in to iCloud", in `amber`

### 1.4 Rename Tab…, Send to Host, the transfer line

**The terminal's ⋯ menu** (1.4a–f) holds Rename Tab… and Send to Host.

- **Where it opens:** on iPad, a ••• button at the right of the tab strip, shown only in the terminal view. On iPhone, a ••• circle left of the tab-count button.
- **Menu:** 256 pt wide, radius 12, `menu` background, `menuShadow`, 5 pt padding.
- **Rows:** 7 by 10 padding, radius 7. A 16 pt glyph in `tint`, then the label, then the shortcut in `faint`. Separators are 1 pt `sep`.

Items:
1. Rename Tab… (⇧⌘R)
2. Send File to Host…
3. Send Photo to Host…
4. separator
5. Split Left and Right ⌘D, Split Top and Bottom ⇧⌘D (not on iPhone)
6. Find… ⌘F
7. Open Folder in SFTP
8. separator
9. Close Pane ⌘W, in `red`

The SFTP view keeps its own Upload. Sending uploads into `~/Downloads` on the host of the pane in
use and types the paths (03-FILES.md §1).

**The tab's menu on the iPad** (long press on a tab; 1.4g/h): the same as the Mac's tab menu.

**Rename Tab (1.4i–n):** a dialog.
- Title "Rename Tab". A name field with a caret.
- Text: "The name stays whatever runs in the tab, until you clear it. Empty: the tab is named after what runs in it."
- Buttons: Rename (default), Clear Name, Cancel.

**The transfer line under a pane (1.4b section):** one line per file, above the status line, background `status`, top border `sep`.
- Each line: direction (↑/↓, 11 pt mono bold), the name in 12 pt mono (ellipsised), a 4 pt progress bar (flexible, at least 36 pt), size or reason, then the action.
- In progress: tint bar, "3.1 of 4.8 MB", Cancel.
- Failed: red bar and red reason ("Failed: no space left on gpu-box"; on iPhone "Disk full"), Dismiss.
- The line is hidden while the pane shows a state line (§8).

---

## 2. Hosts

### 2.1 Host editor (2.1a–h New, 2.1b Edit)

**Container:**

| Device | Presentation |
|---|---|
| Mac | Sheet 560 pt wide, 64 pt from the window top. Title at the top-left (15 pt bold); Cancel and Save at the bottom right. Save is `tint` when enabled, `field` with `faint` text when not. |
| iPad | Form sheet 580 pt wide, at most 700 pt or 92% tall, radius 22. Nav bar 54 pt: Cancel · title · Save. |
| iPhone | Page sheet from 58 pt to the bottom, radius 22 on top, same nav bar. |

**Form:** grouped sections, 20 pt apart. Section titles are 12 pt semibold `sub` with letter-spacing .04em; footers are 12 pt `faint`.
- **Cards:** radius 12, rows separated by 0.5 pt `sep`.
- **Rows:** at least 38 pt tall on the Mac and 46 pt on iOS.
- **Labels:** a 124 pt column (98 pt on iPhone). Text is 13.5 pt on the Mac, 15 on iPad, 16 on iPhone.

| Section | Row | Control | New | Edit (gpu-box) |
|---|---|---|---|---|
| — | Name | text | placeholder "Optional" | gpu-box |
| | Address | text, required | placeholder "Host name or IP address" ("Host, IP or ~/.ssh/config name" on Mac), caret | 100.88.12.4 |
| | User | text | iOS: "Required"; Mac: "stan (yours)" | stan |
| | Port | number | placeholder "22" | — |
| | Through | mono text | placeholder "user@host:port, …" | — |
| | *footer* | "Empty Name: the address names the host. Through: hosts to go through first, as ProxyJump writes them." | | |
| APPEARANCE | Kind | choice ⌄, with the 30 pt kind tile leading | Linux | Linux |
| | Colour | 8 swatches, 24 pt, hues 160, 250, 300, 30, 75, 200, 340 and gray (`oklch(0.7 0.13 h)`); the chosen one has a 2 pt gap and a 2 pt ring of its colour | 160 | 160 |
| | Group | choice ⌄ | None | Home lab |
| | *footer* | "Linux and macOS are set by themselves after the first connection." | | |
| SHELLS | Keep running | segmented: Ask First · Keep Running · Plain Shells | Ask First | Keep Running |
| SECURITY | Forward the SSH agent | switch | off | on |
| | (when on) | warning row, `amberSoft` background, `amber` text: "Anyone with root on this host can use your keys while you are connected." | | shown |
| TRUSTED HOST KEY (Edit only) | ED25519 | read-only; fingerprint in mono under the label | | SHA256:q3Vb… · footer "Trusted on Oct 14, 2026 from Kennt's MacBook Pro." |
| (Edit only) | Remove Host | centred, `red` | | |

Save is enabled when Address is given (and User, on iOS). New Host shows it disabled.

### 2.2 The host card's ⋯ menu (2.2a–f)

The ••• on a card opens a 240 pt menu below it, styled as in §1.4.

Items:
1. Connect
2. Running Shells… (only when the host keeps shells)
3. ✓ Keep Shells Running (check in `tint`)
4. separator
5. Edit… (⌘I on Mac)
6. Copy SSH Command
7. separator
8. Remove (`red`)

On iOS the same items are the system context menu on a long press. The prototype shows the iPad as a popover because it cannot long-press.

### 2.3 Kinds, letters and hues

| Kind | Letter | Default hue |
|---|---|---|
| Linux | L | 160 |
| macOS | M | gray |
| NAS | N | 250 |
| Router | R | 30 |
| Database | D | 250 |
| Raspberry Pi | π | 30 |
| Other | the name's first letter | 300 |

The tile colours use round 2's formula. In the sample data, db-replica is D and bastion (Other) is B.

### 2.4 Groups

- **Group cards** on Hosts are tappable and open the group. "New Group" in `tint` sits at the right of the GROUPS heading.
- **A group opened (2.4a–h):** the header has a 40 pt group tile (2×2 squares in its hue), the name (22 pt bold), "5 hosts · via bastion" and an **Edit Group…** button.
  - Mac and iPad: the group's hosts in the Hosts grid, ending with a dashed "Drag hosts here" card.
  - iPhone: an inset list with "‹ Hosts" back.
- **Group editor (2.4b):**
  - Name; Colour (swatches); Through (mono, "Optional, for all its hosts"). Footer: "Hosts in the group go through this host unless their own Through says otherwise."
  - HOSTS: one row per host (tile, name, "user · via bastion"). Footer: "Move hosts in from the host editor, or drag a host onto the group."
  - Delete Group (`red`, centred). Footer: "Its hosts stay, without a group."
- **New Group (2.4c a–d):** the same form without the hosts and Delete. Create stays disabled until a name is given.
- **Dragging onto a group (Mac, iPad; 2.4c e–h):**
  - The target card gets a `tintSoft` background, a `tint` border and "Move here" in `tint`.
  - The dragged host card floats over it: rotated −2.5°, shadow 0 16 32 rgba(0,0,0,.28).
  - Use the system's drag and drop; only the target styling is ours.

### 2.5 Hosts from `~/.ssh/config` (Mac; 2.5a/b)

A section at the bottom of Hosts: "FROM ~/.SSH/CONFIG", with the note "read from the file, never written · not synced".

- **Cards:** the same 60 pt card but with a transparent background and a dashed `cardBd` border, so it does not read as a synced host.
- **Card content:**
  - The kind tile, chosen from what sdTerm can tell, else Other.
  - The Host alias in 13 pt mono.
  - HostName and User in `sub`.
  - A "config" tag: 9.5 pt mono, 1 pt `cardBd` border, radius 4.
- **Menu:** Connect · Running Shells… · Keep Shells Running · Copy SSH Command. No Edit or Remove.

### 2.6 The keep-shells question (2.6a–h)

Dialogs share one design, used for §2.6, §7 and §10:

- **Card:** 470 pt wide on the Mac (64 pt from the top, buttons in a row at the right, default rightmost, 32 pt tall, radius 8); 450 pt centred on iPad; a bottom sheet on iPhone (radius 22 on top, padding 24 / 22 / 40, buttons stacked full width, 48 pt tall, radius 12, default first).
- **Header:** a 44 pt icon tile (radius 12) and the title (18 pt bold), with a kicker under it (12.5 pt `sub`).
- **Body:** paragraphs at 14 / 21 in `sub`.
- **Details:** a `field` block of key–value rows. Keys are 88 pt wide in 12.5 pt `sub`; values are 12 pt mono and wrap anywhere, so a full fingerprint is always visible.
- **Fields:** 42 pt tall with a 1.5 pt `tint` border when focused. Secrets show as 20 pt dots with 2 pt spacing.
- **Foot note:** optional, 12 pt `faint`, centred.

Content of this dialog:

- **Icon:** the host's tile.
- **Title:** "Keep shells running on gpu-box?"
- **Kicker:** "First connection · stan@100.88.12.4"
- **Text** (verbatim from the request): "sdTerm can put a small program, spectashell-keeper, in ~/.local/share/spectashell on the host. Its shells then keep running when the connection drops or sdTerm leaves the screen, and come back with their screen. Without it, a shell there ends with its connection."
- **Details:** Program "spectashell-keeper · 2.6 MB" · System "Linux aarch64" · Shell files "not changed".
- **Buttons:** **Keep Shells Running** (default) · Plain Shells.
- **Foot:** "Asked once for this host. Change it in the host's editor."

### 2.7 Running Shells… for one host (2.7a–h; listing and error 2.7b)

A form sheet titled "Shells on gpu-box" with Done.

Rows are the host's keepers, oldest first. Each row has:
- a 30 pt tile: `$` in the host's hue, or `■` in gray once the program has ended;
- the program name;
- "folder · how long" under it;
- on the right, "open here" in `tint`, or "on iPad", "at prompt" or "exit 0" in `faint`, then a chevron.

Footer: "Oldest first. Choosing one opens it here and takes it from the device that holds it."

| State | Shows |
|---|---|
| Listing | One row: a 16 pt ring spinner and "Asking gpu-box for its shells…" |
| Error | A red row (`redSoft` background): "Could not connect to gpu-box: connection timed out after 15 seconds.", then Try Again, centred |

---

## 3. Snippets

### 3.1 The library (3.1a–h)

**Header (Mac, iPad):**
- Title "Snippets", 22 pt bold.
- "24 snippets · synced through iCloud".
- A search field (240 pt wide, 34 pt tall).
- **New Snippet**.

**Body:** one section per group. Each heading shows the group's name and its count in `faint` ("GPU 9").

**Row (Mac, iPad):** 54 pt tall.
- A ≡ handle (`faint`) for reordering.
- A 30 pt `{ }` tile in `tintSoft` / `tint`.
- The name (13.5 pt medium), with the text's first line in mono 12 pt `sub` under it.
- The hosts it shows on, in a 150 pt column ("gpu-box, build-01", "All hosts").
- "↵ Run" in `tint` or "Paste only" in `faint`, in an 84 pt column.
- An Edit button.

The row being dragged lifts: `card` background, a `tint` 1 pt ring, shadow 0 14 32 rgba(0,0,0,.25), translateX 10 pt and rotated −0.6°.

**iPhone:**
- Nav bar with Edit on the left and "+" on the right.
- Large title "Snippets" (32 pt), the sub line and a search field.
- Inset lists: tile, name, first line of the text, chevron.

### 3.2 The editor (3.2a–h)

| Section | Row | Control |
|---|---|---|
| — | Name | text |
| | Text | multi-line mono block (`termBg`, 1 pt `sep` border, radius 8, 12.5 / 20) |
| — | Press Return after it | switch. Footer when on: "Run sends the text and Return. Paste sends only the text." Off: "Run and Paste both send only the text." |
| WHERE IT SHOWS | Hosts | segmented: All Hosts · Chosen Hosts |
| | Chosen (when Chosen Hosts) | chips in `tintSoft`/`tint`, mono 12 pt, 26 pt tall, plus a dashed "+ Add" chip. Footer: "Shown only in panes on gpu-box and build-01." |
| | Group | choice ⌄ |
| — | Delete Snippet | `red`, centred |

### 3.3 The iPhone's snippets sheet (3.3a/b)

The key row's `{ }` opens a medium-detent sheet, 64% of the screen, over the terminal.
- Title "Snippets" with Done, then a search row.
- Grouped lists of snippets: tile, name, first line in mono.
- A tapped snippet expands to its full text and three buttons, 34 pt tall: **▶ Run** (`tint`), Paste, Edit.
- Footer: "Snippets for gpu-box and for all hosts."

### 3.4 Empty states (3.4a–j)

**Library:** a centred block, at most 440 pt wide.
- A 64 pt `{ }` tile (radius 18, `tintSoft` / `tint`).
- "No snippets yet" (22 pt bold).
- Text: "Save the commands you type often. Run one from the terminal's side panel or the key row's { } key. Snippets sync to your other devices."
- **New Snippet**.

**Right panel (Mac, iPad):**
- A 44 pt tile.
- "No snippets for gpu-box".
- "Save a command you type often, then run it from here."
- **New Snippet**.

---

## 4. Keys and Known Hosts

### 4.1 Keys (4.1a–h)

**This device's key card:** radius 14, `card`, padding 16 by 18.
- **Header:**
  - A 44 pt ⚷ tile (`tintSoft` / `tint`).
  - "sdTerm on Kennt's iPad" (16 pt semibold), with "ECDSA P-256 · Secure Enclave" under it.
  - A "This device" tag on the right (11.5 pt semibold `tint` on `tintSoft`).
- **Details block:** Fingerprint (full, mono), Made (Oct 23, 2026), On hosts (gpu-box, nas, build-01, staging-api).
- **Buttons:** **Copy Public Key** (`tint`) and Share Public Key (`field`).
- **Note:** "A host learns this key after one password login; sdTerm then offers to add it to the host's authorized_keys."

**EARLIER KEYS OF THIS DEVICE** ("kept for reference"):
- Each row: type and fingerprint, "Replaced Oct 2, 2026", and how many hosts it was removed from ("removed from 3 of 4 hosts").

**Mac only — IN ~/.SSH AND THE SSH AGENT** ("used by sdTerm, owned by you"):
- A dashed, transparent card.
- Rows: file or agent name (mono), fingerprint, type, where it lives, and "read-only".

There is no import button and no vault.

### 4.2 Known Hosts (4.2a–h)

- **Header:** title, "Host keys sdTerm trusts · synced to your devices", and search.
- **Banner** (`redSoft`, `redBd`, red "!"): "[nas]:2222 presented a different key at 16:40 and was refused." with **Review…**, which opens §7.2.
- **TRUSTED BY SDTERM:** each row has:
  - a ✓ tile (`tintSoft`);
  - the host as known_hosts names it ("gpu-box", "[bastion]:2222"), in mono;
  - the fingerprint;
  - the algorithm;
  - "synced";
  - **Forget Key** (`red` text).
- **The changed host** is first, with a red "!" tile and "key changed" in `red`.
- **iPhone:** "Key changed · refused at 16:40" as its sub line, and chevrons instead of buttons. Forget is the swipe action.
- **Mac only — ~/.SSH/KNOWN_HOSTS** ("your file · read, never written"): a dashed, read-only list.

---

## 5. Port Forwarding (new behaviour; 5a–h)

- **Header:** "Port Forwarding", "Ports on your hosts, opened on this device", **New Forward**.
- **iPad and iPhone banner** (`amberSoft`): "Forwards run only while sdTerm is on screen. They stop when you switch away, and start again when you come back."
- **RUNNING NOW** ("from the Info panel or the status line"): each row has:
  - a `:` tile;
  - "gpu-box :8188" in mono, with the process under it ("ComfyUI · python");
  - "→ localhost:8188" in mono `tint`;
  - how long it has run;
  - **Open in Browser** (`tintSoft`) and Stop.
- **A taken port:** shown as "→ localhost:6007" with "6006 was in use here" in the sub line.
- **SAVED** ("start with each host's first connection"): each row has "gpu-box → localhost:8188", "opens at localhost:8188 · starts with the first connection", and an on/off switch.
- **iPhone:** keeps Open in Browser; Stop is the swipe action.

The Info panel's "Forward" and a port in the status line create a running forward and open this list.

## 6. History (6a–h)

The proposal is kept: commands run in every shell, newest first.

- **Header:** "History", "Commands run in every shell, from shell integration", search.
- **Filter chips:** All hosts · gpu-box · build-01 · Failed. 30 pt tall, radius 15; the selected chip is `text` on `bg`, inverted.
- **Sections** by day (TODAY, YESTERDAY). Each row has:
  - the mark (✓ `tint`, ✗ `red`, ● `amber` still running);
  - the command, 13.5 pt mono;
  - host · folder;
  - the duration (70 pt column, right-aligned);
  - the time (56 pt column).
- **Selecting a row** shows **Run Again** (types it into the pane in use) and Copy.

---

## 7. Questions a connection asks

All are the dialog of §2.6.

| § | Icon | Title / kicker | Body | Details / fields | Buttons |
|---|---|---|---|---|---|
| 7.1 | ? on `field` | "Trust router?" / "First connection · admin@192.168.1.1" | "sdTerm has not connected to router before. If you can, check this key against the one router shows for itself." | Key type RSA 3072; Fingerprint (full) | **Trust and Connect** · Cancel. Foot: "A trusted key syncs to your other devices, so they will not ask again." |
| 7.2 | ✕ on `redSoft` | "gpu-box's host key changed" / "sdTerm refused the connection" | "Someone between you and gpu-box could be presenting a different key, or the host was reinstalled. If you did not expect this, do not connect; ask whoever runs gpu-box for its fingerprint." | Presented (in `red`), Trusted, Since | **Cancel** (default) · Forget Old Key… (`field`, red text) |
| 7.2b | ✕ | "Forget gpu-box's old key?" | "The next connection will ask you to trust the key gpu-box presents now. The old key is forgotten on all your devices." | — | **Forget Key** (red fill, white text) · Cancel |
| 7.3 | ••• | "Password for stan@db-replica" / "via bastion" | "Not stored anywhere." | Password: secure field | **Continue** · Cancel |
| 7.3b | ⚷ | "Passphrase for id_ed25519" / "~/.ssh/id_ed25519 · build-01 accepts this key" | "Not stored anywhere." | Passphrase: secure field | **Continue** · Cancel |
| 7.3c | # | "bastion asks" / "stan@bastion:2222" | The host's name and instruction in a `field` box, shown as sent | One field per prompt, hidden or shown as the host asks ("Passcode or option (1-1):" shown, mono) | **Continue** · Cancel. Foot: "What bastion asks is shown as it sends it. Nothing is stored." |
| 7.4 | ⚷ on the host tile | "Log in to db-replica with this device's key from now on?" | "sdTerm adds this device's public key to ~/.ssh/authorized_keys on db-replica, and removes this device's earlier keys there." | Key, Fingerprint, Comment | **Add Key** · Not Now |
| 7.5 | — | The system's Face ID prompt | Reason text: "Connect to gpu-box" | — | (system) |

---

## 8. A pane's states (8.1–8.9)

A **state line** replaces the status line under the terminal.

- **Layout:** padding 11 by 14, wrapping. A 26 pt round icon, then the title (13.5 pt semibold) above the detail (12 pt `sub`), then the actions on the right (30 pt tall, radius 8; the primary action is `tint`).
- **Dimming:** the terminal's last screen dims behind it by the opacity shown below.

| State | Tone | Icon | Title | Detail | Actions | Screen |
|---|---|---|---|---|---|---|
| Connecting | neutral (`status`, `field` icon) | ◌ | Connecting to gpu-box… | stan@100.88.12.4 · via Tailscale | — | empty (0) |
| Reconnecting | neutral | ↻ | Reconnecting to gpu-box… | The connection dropped. The shell keeps running there and comes back with its screen. | — | 40% |
| Taken by another device | neutral | ⇆ | The connection to gpu-box ended (Mac's own shells: "Another device took this shell over") | Kennt's MacBook Pro opened this shell. It still runs on gpu-box. | **Take Back** | 40% |
| Connection lost (plain) | warning (`amberSoft`) | ! | The connection to nas ended | Network is unreachable. Nothing on nas kept this shell. | **Reconnect** | 40% |
| Host key changed | error (`redSoft`) | ✕ | Could not connect to gpu-box | Its host key changed, so sdTerm refused the connection. | Forget Old Key… (red text) · Reconnect | 25% |
| The shell ended | neutral | ■ | Process exited with code 3 / Process ended by SIGHUP | python -m pytest tests/ · after 3.2 s | **Reconnect** (host) | 55% |
| The keeper ended | neutral | ■ | This shell on gpu-box has ended | Its program ended and its keeper closed. | — | 55% |
| Gone after a host restart | warning | ↺ | gpu-box restarted, and this shell ended with it | Reopen starts a shell in ~/comfy-pipeline and resumes Claude Code where it was. | **Reopen** | 40% |
| Could not open | error | ! | Could not connect to gpu-box | Connection timed out after 15 seconds. | **Reconnect** | empty |

The states and actions are fixed by the request. The text may change.

---

## 9. Settings

**Presentation:**

| Device | Settings appears as |
|---|---|
| Mac | The Settings window: 700 × 640, a 30 pt titlebar, then a toolbar of tabs (74 × 50 each: glyph above label). The selected tab has a `field` background and `tint` text. Each tab shows its own form. |
| iPad | A form sheet with Done. |
| iPhone | The Settings tab: a large title, then the form. |

**Mac tabs:** Text · Colours · Keyboard · Shell · Triggers · iCloud.

**Sections**, top to bottom:

| Section | Rows |
|---|---|
| CONNECTIONS (iPhone only) | Keys ›, Known Hosts › 9, Port Forwarding › 2 running, History › — each with a 30 pt tile |
| TEXT | Font: D2Coding ⌄ · Size: 14 pt (12 pt on iPhone) with a −/+ stepper · a preview in the terminal font ("stan@gpu-box:~$ ls -la", "한글 입력 · 0O 1lI {}[] ->"). Footer: "D2Coding is the default when Korean is one of this device's languages. SIL Open Font License 1.1." |
| COLOURS | Five swatches (Automatic, half dark and half light; Night; Paper; CDE; Solarized). Each is 50 pt tall with a two-line mono sample; the chosen one has a `tint` ring and label. Footer: "Automatic follows the system's light and dark appearance." |
| KEYBOARD | Mac: Use Option as Meta. iOS: Key Row › 13 keys; Show the key row with a hardware keyboard; Use Option as Meta |
| BELL AND SCROLLING | Bell; Show the scroll bar |
| SHELL | Shell integration; Notify when a command ends: "After 20 seconds ⌄" (10 s, 20 s, 1 min, 5 min, never). Footer: "Marks prompts and commands and reports the folder. It is injected when a shell starts; your shell files are not changed." |
| TRIGGERS (iOS) | Triggers › 3: pushes the Triggers page with "‹ Settings" |
| ICLOUD | Sync through iCloud; Status (see below); Sync Now (disabled when not signed in). Footer: "Hosts, groups, snippets, triggers and trusted host keys. This device's key and your passwords never leave it." |
| SDTERM 1 (iOS) | See §10 |

**Triggers (9.2):**
- One section per trigger, titled with its name: Pattern (mono), Highlight the line, Notify.
- Then **New Trigger**.
- Footer: "A trigger watches every line a shell prints. A notification for a pane not in front goes to Notification Centre."

**iCloud status (9.3):**

| State | Text | Colour |
|---|---|---|
| Up to date | "Up to date · 16:41" | `tint` |
| Syncing | "Syncing…" | `sub` |
| Off | "Off" | `faint` |
| Not signed in | "Not signed in to iCloud" | `amber` |
| A problem | The problem's sentence, e.g. "iCloud is full, so changes stay on this device" | `red` |

## 10. Trial and purchase (iPad and iPhone)

All three are the dialog of §2.6, with the tint "1" or "$_" tile.

| Screen | Title / kicker | Body (copy decided) | Buttons |
|---|---|---|---|
| 10.1 Before the trial | "Try sdTerm for 14 days" | "Try everything for 14 days. When the trial ends, the shells already running keep working; opening a new shell or connection needs sdTerm 1 ($24)." | **Start Trial** · Restore Purchases (link) |
| 10.2 Purchase (from Settings) | "sdTerm 1" / "One purchase for iPad and iPhone" | "sdTerm 1: yours to keep, with all 1.x updates; sdTerm 2 at 50% off for owners." Price row: "$24 · from the App Store" (the real price comes from StoreKit) | **Buy for $24** · Restore Purchases · Not Now |
| 10.3 After the trial ends (only when a new shell or connection is asked for) | "Your trial has ended" / "Opening a new shell needs sdTerm 1" | "Your open panes and the shells kept on your hosts stay usable: you can see them, type in them and close them." + the purchase line | **Buy for $24** · Restore Purchases · Not Now |

- **During the trial:** Settings shows "Trial · 12 days left", **Buy sdTerm 1 · $24** and Restore Purchases, with the footer "When the trial ends, shells already running keep working." The sidebar card stays as in round 2. Nothing else nags.
- **Bought (10.4):** Settings shows "sdTerm 1 · Bought ✓" in `tint` and Restore Purchases, with the footer "Every 1.x update is included."
- The word "lifetime" is never used.

## 11. iPhone

- **Tab switcher (11.1):** a two-column grid, 14 pt row gap and 12 pt column gap, under "5 Tabs" and Done.
  - **A tab open here:** a 170 pt preview of its screen. The waiting tab has a 2 pt `amber` ring.
  - **Other tabs:** a 96 pt `card` showing where the tab is and what it is ("On Mac · ~/sdTerm · 2 h · opening takes it here", "Kept on staging-api · ~/app · at prompt · 3 d", "/home/stan · 9 items · 1 upload").
  - **Under each:** the 16 pt tile, the title and the dot.
  - **Bottom bar:** "Swipe a tab away to close it" and **+ New Tab**.
- **Panes in a tab (11.2):** a 40 pt strip under the header, background `chrome`, with one chip per pane.
  - Chips are 28 pt tall, radius 14, in 12 pt mono: "1  claude", "2  nvidia-smi", each with its state dot. The current pane's chip is `sel`.
  - Swiping the terminal sideways also moves between panes; "swipe to move" sits at the right of the strip.
  - The header's subtitle no longer says "pane 1 of 2".
- **Send to Host and Rename Tab…** are in the ⋯ menu (§1.4).

## 12. Empty and first-launch states

- **No hosts yet (iPad, iPhone; 12.1):** replaces Hosts.
  - A 64 pt `$_` tile.
  - "Add your first host".
  - "sdTerm opens shells on your servers, NAS and routers over SSH. Where it may keep them, shells keep running when you leave and come back with their screen."
  - **New Host**.
  - A foot line: "Hosts you add on your other devices arrive here through iCloud."
  - The Mac never shows this screen; it lists its `~/.ssh/config` hosts.
- **No shells running (12.2):** the Running section becomes an 88 pt dashed box: a 40 pt `$_` tile, "No shells running" and "Shells you open on a host that keeps them show here, and stay here after you leave."
- **iCloud not signed in (12.3):** nothing is blocked; the state is only shown in text.
  - The sidebar's device row reads "Not signed in to iCloud" in `amber`.
  - The empty Hosts foot reads, in `amber`: "Not signed in to iCloud: hosts you add on your other devices will not arrive here. Sign in from the system's Settings; sdTerm works without it."

---

## Component props

To reproduce any frame, mount `SdTermApp3` with:

| Prop | Values |
|---|---|
| `device` | `mac`, `ipad`, `ipad-portrait`, `iphone` |
| `theme` | `dark`, `light` |
| `view` | `hosts`, `terminal`, `files`, `snippets`, `keys`, `known`, `forwards`, `history`, `group`, `settings` (iPhone), `triggers` (iPhone), `switcher` (iPhone) |
| `tab` | `home`, `term`, `train`, `files`, `zsh` |
| `sheet` | `hostNew`, `hostEdit`, `groupNew`, `groupEditor`, `keepShells`, `runningShells`, `runningShellsLoading`, `runningShellsError`, `snippetEditor`, `snippetsSheet`, `trustHost`, `keyChanged`, `forgetConfirm`, `password`, `passphrase`, `kbInteractive`, `addKey`, `faceId`, `renameTab`, `settings`, `settingsBought`, `triggers`, `trialStart`, `purchase`, `purchaseEnded` |
| `menu` | `host`, `term`, `tab` |
| `paneState` | `running`, `connecting`, `reconnecting`, `taken`, `lost`, `keyChanged`, `exited`, `signal`, `keeperEnded`, `restarted`, `failed` |
| `transfer`, `keyboard`, `sidebar`, `drag` | booleans |
| `empty` | `hosts`, `running`, `snippets` |
| `icloud` | `ok`, `syncing`, `off`, `signedOut`, `error` |

## Not designed yet

- The Key Row editor (choosing and ordering keys) and the font picker's list.
- The host editor's Kind and Group pickers as open menus (they are system pop-up menus).
- A trigger's own editor. Triggers are edited in place in their sections.
- The New Forward form.
- The File Provider and the file manager (03-FILES.md §2, M7).
