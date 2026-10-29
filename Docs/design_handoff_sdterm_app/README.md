# Handoff: sdTerm app UI — Mac, iPad, iPhone (dark and light)

> **Round 3 (current).** This README is the base spec: window structure, Hosts, terminal, SFTP, key row, tokens. **[ROUND3.md](ROUND3.md)** covers everything round 3 added or changed: the Mac's system tabs, the two kinds of Running card, host kinds, the host editor, groups, `~/.ssh/config` hosts, snippets, keys, known hosts, port forwarding, history, the connection questions, pane states, settings, trial and purchase, the iPhone switcher, and the empty states. Where the two disagree, ROUND3.md wins. `ROUND3_REQUESTS.md` is the request it answers.

## Overview

These are the screens of sdTerm, the terminal for Mac, iPad and iPhone described in
`Docs/design/01-DESIGN.md`. This bundle covers the app layer's UI (`client/sdTerm/`, plus what
`TerminalKit` exposes publicly): the host book, the running shells, the terminal pane with its
right-hand panel, SFTP, and the iPad and iPhone key row and soft keyboard. Every screen exists in
dark and light.

The design's rules still apply (01-DESIGN.md and the documents it points to). Where this handoff and
the design disagree on behaviour, the design wins. This handoff only decides how things look and
where they sit.

## About the design files

The files in `design/` are **design references made in HTML**. They are prototypes that show the
intended look and behaviour; they are not code to ship. The task is to rebuild them natively,
following the design (01-DESIGN.md §6 and the documents it points to):

- **Mac:** AppKit windows (`NSWindow`). Use the platform's `NSSplitViewController` sidebar, with the
  system toggle in the toolbar. Panes go in SwiftUI. Tabs are the system's window tabs
  (05-WINDOWS.md §1).
- **iPad:** `UISplitViewController` or `NavigationSplitView`, scenes, and the window's own tab strip
  when it has more than one tab (05-WINDOWS.md §1).
- **iPhone:** a navigation stack, one pane at a time, and a tab bar on non-terminal screens
  (05-WINDOWS.md §1, 04-APP.md §4).
- **Terminal pane, key row and find:** use TerminalKit's views and leave its rendering unchanged. This design only sets the colours, the chrome around the pane and the status line.

To view the prototypes, open `design/sdTerm v3.dc.html` in a browser, in the same folder as `support.js` (round 3, current). Pick a section (1–12, numbered as ROUND3_REQUESTS.md), a theme and a device at the top; pan and zoom to move around. `design/sdTerm v2.dc.html` is round 2, kept for comparison.

The round-3 components:
- `design/SdTermApp3.dc.html`: the app frame for every device: sidebar, tabs, Hosts, terminal, SFTP, menus. Its props are listed in ROUND3.md.
- `design/SdTermLib.dc.html`: the library screens (Snippets, Keys, Known Hosts, Port Forwarding, History, a group, the iPhone switcher, empty states).
- `design/SdTermSheet.dc.html`: every sheet, dialog and the Settings forms.

Each component's logic and data is in the `<script data-dc-script>` block at its bottom. `design/SdTermApp.dc.html` is round 2's frame.

## Fidelity

**High fidelity** for layout, hierarchy, spacing, colours and copy.

- **Icons:** the prototypes use text glyphs (▤ ● ⇅ ⇄ {} ⚷ ✓ ↺ ⌨) in their place. Replace each with the SF Symbol named in the table under "Sidebar".
- **Fonts:** the prototypes use JetBrains Mono for monospace only because it was easy in a browser.
  Use SF Mono, or D2Coding where the device has Korean among its languages, as 04-APP.md §3 says.
- **Native controls:** sizes follow Apple's defaults (sidebar row heights, toolbar height, keyboard). Where a native control exists, use it and let the system decide its exact metrics.

## Frames in `sdTerm v2.dc.html`

| Id | Device | View | Theme | State |
|---|---|---|---|---|
| 1a / 1b | Mac 1280×800 | Hosts | dark / light | sidebar open |
| 1c / 1d | Mac | Terminal | dark / light | sidebar collapsed, right panel open |
| 1e / 1f | Mac | SFTP | dark / light | sidebar open |
| 2a / 2b | iPad landscape 1180×820 | Hosts | dark / light | sidebar open |
| 2c / 2d | iPad landscape | Terminal | dark / light | sidebar collapsed, right panel open |
| 3a / 3c | iPad portrait 820×1180 | Terminal | dark / light | soft keyboard hidden |
| 3b / 3d | iPad portrait | Terminal | dark / light | soft keyboard shown |
| 3e / 3f | iPad portrait | Hosts | dark / light | sidebar open, over the content |
| 4a / 4b | iPhone 390×844 | Hosts | dark / light | — |
| 4c / 4e | iPhone | Terminal | dark / light | soft keyboard hidden |
| 4d / 4f | iPhone | Terminal | dark / light | soft keyboard shown |
| 4g / 4h | iPhone | SFTP | dark / light | — |

---

## Screens

### 1. Window structure (Mac and iPad)

The window is a row: **sidebar | main column**. The main column is a stack: (Mac only: **toolbar**), **tab strip**, **content**.

**Sidebar**
- Width 220 pt on the Mac and 270 pt on the iPad. Background `side`, with a 1 pt right border in `sep`. Padding: 0 on top, 10 on the sides, 12 at the bottom.
- **Header**, 52 pt tall:
  - Mac: the traffic lights on the left. When the sidebar is collapsed they move into the toolbar.
  - iPad: the title "sdTerm", 20 pt bold, letter-spacing −0.01em.
  - The sidebar toggle sits at the right of the header, a 32×28 hit area drawn in `tint`. Use SF Symbol `sidebar.left`.
- **Sections:** each has a heading, 11 pt semibold in `faint`, with padding 12 / 8 / 5.
  - Row height: 30 pt on the Mac, 40 pt on the iPad.
  - Rows have a 7 pt radius and a 10 pt gap between icon and label. Label is 13 pt on the Mac and 15 pt on the iPad. The count sits on the right, 11.5 pt in `faint`.
  - The selected row has background `sel` and its icon in `tint`.
  - Hover or press uses `hover`.

| Section | Row | SF Symbol | Count | Goes to |
|---|---|---|---|---|
| Connections | Hosts | `server.rack` | 12 | Hosts view |
| | Running | `circle.fill` (always `tint`) | 4 | Hosts view, scrolled to Running |
| | SFTP | `arrow.up.arrow.down` | — | SFTP view |
| | Port Forwarding | `arrow.left.arrow.right` | 2 | Port Forwarding (ROUND3.md §5) |
| Library | Snippets | `curlybraces` | 24 | Snippets library (ROUND3.md §3) |
| | Keys | `key` | — | Keys (ROUND3.md §4) |
| | Known Hosts | `checkmark.shield` | 9 | Known Hosts (ROUND3.md §4) |
| | History | `clock.arrow.circlepath` | — | History (ROUND3.md §6) |

A row is shown only when its screen is built (ROUND3_REQUESTS §1.3).

- **Trial card**, pinned to the bottom (01-DESIGN.md §8.3). It shows on iPad and iPhone only; the
  Mac app is free, so **leave the card out on the Mac**. Round 3's prototype leaves it out on the
  Mac. It waits for the purchase (milestone M6).
  - Radius 11, background `card`, 1 pt border in `cardBd`, padding 11 by 12.
  - Top row: "Trial" in 12.5 pt semibold, with "12 days left" on the right in `sub`.
  - A 4 pt progress bar: track in `sep`, fill in `tint`, showing the share of the 14 days used.
  - Below it: "Shells already running keep working after it ends." in 11 pt `sub`.
- **Device row** under the card: a 28 pt avatar circle (background `tintSoft`, initials in `tint`), the device name in 13 pt, and "iCloud · synced 1 min ago" in 11 pt `faint`.

**Collapsing the sidebar**
- **Mac and iPad landscape:** the sidebar sits in the layout and collapses to zero width.
  - Mac: the traffic lights and the toggle move into the toolbar's leading edge.
  - iPad: a toggle (38×34, symbol drawn at 19×15) appears as the first item of the tab strip.
- **iPad portrait:** the sidebar floats over the content. It is absolutely positioned with a shadow of 0 0 40 rgba(0,0,0,.3) and a 28% black dim behind it. Tapping the dim closes it, and so does choosing a row. This is the system's portrait split view behaviour, so use the native one.
- The open or closed state is remembered per window.

**Mac toolbar**, 52 pt tall, background `chrome`, 1 pt bottom border in `sep`:
- Title: 14 pt bold.
- Subtitle: 11 pt `sub`, e.g. "12 hosts · 4 shells running" or "keeper · ~/comfy-pipeline".
- A flexible space.
- A search field, 220×28, radius 7, background `field`.
- "+" for a new host or shell.
- The right-panel toggle (`sidebar.right`): `tint` when the panel is open, `sub` when it is closed.

**Tab strip**
- **Mac:** superseded by ROUND3.md §1.1. The Mac uses macOS's own window tab bar, so sdTerm does not draw it.
  - Tabs share the width equally, up to 260 pt each.
  - The active tab has background `win` and side borders in `sep`.
- **iPad:** 52 pt tall, background `win`, padding 0 10, 6 pt gaps.
  - Pill tabs, 36 pt tall, radius 10, up to 210 pt wide.
  - The active tab is `sel` with text in `text`; inactive tabs have text in `sub`.
  - On the right: the right-panel toggle (landscape only).
- **Each tab:**
  - On the left, an 18 pt host tile with radius 5 (see host tiles below).
  - The title, ellipsised: "claude — gpu-box", "train.py — gpu-box", "SFTP — gpu-box", "zsh —
    MacBook Pro". It follows 05-WINDOWS.md §1's naming rule.
  - On the right, a 7 pt status dot: `amber` = waiting for you (04-APP.md §5), `tint` = a running
    program in a keeper, `faint` = an idle local shell, none = the Hosts or SFTP tab.
- **First tab (iPad):** "Hosts", fixed width up to 110 pt. On the Mac, Hosts is an ordinary system tab (ROUND3.md §1.1).
- A "+" button follows the last tab.

### 2. Hosts view (Mac and iPad)

Background `bg`, padding 18 by 22, 22 pt between sections. Section headings are 12 pt semibold in `sub` with letter-spacing .04em, and sit 10 pt above their content.

- **Search row (iPad only):**
  - A search field, flexible width, 38 pt tall, radius 10, background `field`, placeholder "Search hosts, shells, folders".
  - A sort control: "Last used ⌄".
  - A primary button: "+ New Host", 38 pt tall, background `tint`, text `onTint`, 14.5 pt semibold.
- **RUNNING:** next to the heading, in 12 pt `faint`: "kept by keepers · opening one moves it to this device". A 3-column grid of cards, 12 pt gaps.
  - **Card:** radius 14, background `card`, 1 pt border in `cardBd`.
  - **A waiting card** has background `amberSoft` and border `amberBd`.
  - **Top:** an 86 pt preview strip of the shell's last lines, in `termBg`. Monospace 9.5/15.2 in `termDim`, padding 9 by 11, with a bottom border in `sep`.
  - **Bottom row**, padding 10 by 12:
    - An 8 pt status dot.
    - The name, 14 pt semibold.
    - The host and folder, in 11 pt monospace `sub`.
    - On the right, the state in 12 pt semibold: "Waiting" in `amber`, "6 h 12 m" (how long it has run) in `sub`, or "on Mac" in `sub`.
  - **Tap:** opens or focuses that shell's tab. If another device holds the shell, this takes it
    over (02-CONNECTIONS.md §3).
- **GROUPS:** a 4-column grid. Each card is 56 pt tall with radius 12. It has a 32 pt tile drawing a 2×2 grid of squares in the group's hue, the name in 14 pt semibold and a count in 11.5 pt `sub`. The groups are Home lab, Work ("5 · via bastion"), Cloud and Routers.
- **HOSTS:** a 3-column grid, 10 pt gaps. Each card is 60 pt tall, radius 12, background `card`, border `cardBd`. On hover the border turns `tint`.
  - **Host tile:** 36 pt, radius 10, holding a one-letter monogram in bold monospace (the set is fixed in ROUND3.md §2.3: L Linux, M macOS, N NAS, R Router, D Database, π Raspberry Pi, first letter for Other). Tile colours come from the host's hue (see tokens).
  - **Keeper badge:** an 11 pt dot in `tint` with a 2.5 pt ring in `card`, at the tile's
    bottom-right. It shows when the host is allowed to keep shells running (02-CONNECTIONS.md §3).
  - **Text:** the name in 14 pt medium, then a subtitle in 11.5 pt `sub`. When shells are running there, the subtitle turns `tint`: "2 shells running".
  - On the right, "•••" opens the host's menu.
  - **Tap:** connects. The first connection asks whether to keep shells running on that host
    (02-CONNECTIONS.md §3; ROUND3.md §2.6).

### 3. Terminal view (Mac and iPad landscape)

Layout: **terminal column | right panel (310 pt, can be closed)**.

**Terminal column**, background `termBg`:
- **Output grid:** two columns, a 62 pt gutter and the text.
  - Font size: 13 pt on the Mac, 13.5 on the iPad, 11.5 on the iPhone. Line height 1.62.
  - Padding: 14 on top, 18 on the right, 12 at the bottom.
- **Gutter marks** come from shell integration's OSC 133 marks and sit on each prompt line. They are 10.5 pt, right-aligned, with 12 pt right padding.
  - `✓ 0.4s` in `tint`: exit 0, with the duration.
  - `✗ 3.2s` in `red`: a non-zero exit.
  - `● 6m` in `amber`: still running and waiting for you.
- **Prompt colours:** the folder in `tint`, the branch in `termDim`. Each command block gets a 10 pt top margin.
- **Agent choice box:** what the program draws when it asks the user to pick an option, as Claude Code does.
  - Background `amberSoft`, 1 pt border in `amberBd`, radius 8, padding 9 by 13, at most 440 pt wide.
  - The highlighted option is in `amber`, weight 500.
  - This is the program's own output, not app chrome. The colour is shown only for how it reads against the themes. Draw nothing extra here.
- **Status line** (04-APP.md §2 "Show Status Line"): 28 pt tall (24 on the iPhone), background
  `status`, top border in `sep`, 11 pt monospace in `sub`.
  - From the left: a 6 pt state dot, then the state word ("waiting" in `amber` when waiting).
  - Then, separated by │ in `faint`: "keeper on gpu-box", the branch, the listening ports (":8188 :6006").
  - On the far right: the size, "142 × 38".
  - The data comes from the keeper's Info frame (KEEPER.md §6).

**Right panel**, background `side`, left border in `sep`:
- **Segmented header**, 46 pt tall: Snippets `{}`, History `↺`, Info `i`. Each segment is 30 pt tall with radius 8. The active segment has background `tintSoft` and text `tint`.
- **Snippets:**
  - A search field.
  - Cards with radius 11, background `card` and border `cardBd`. Each has a 28 pt `{ }` tile (`tintSoft`/`tint`), the name in 13 pt medium, and "Group · preview" in 10.5 pt monospace `faint`.
  - **Expanded card:** background `tintSoft`, border and title in `tint`. It shows the code in a `termBg` block (11.5 pt mono) and three buttons, 30 pt tall: **▶ Run** (`tint` background), **Paste** and **Edit** (`field` background).
  - Fields follow sdterm (name, text, enter, hosts; 04-APP.md §3).
- **History:**
  - A caption: "Commands in this shell, from shell integration".
  - Rows with a mark (✓ ✗ ●, coloured as the gutter), the command in 12 pt mono, and the duration or time in 11 pt `faint`.
- **Info:**
  - A card of key/value rows: Program, Folder, Branch, Keeper, Held by, Resume. These come from the
    Info frame and 02-CONNECTIONS.md §3.
  - Then "LISTENING PORTS", one row per port: the port in mono `tint`, the process name, and a "Forward" action.

### 4. Terminal view — iPad portrait and iPhone (soft keyboard)

There is no right panel. Below the status line sit the **key row** and, when shown, the **soft keyboard**.

- **Key row:** sdterm's `TerminalKeyRow` (04-APP.md §4).
  - Height: 50 pt on the iPad, 46 on the iPhone. Background `krBg`, top border in `sep`. It scrolls sideways on the iPhone.
  - Keys: ⌨ (show or hide the keyboard), esc, tab, ctrl, ↑ ↓ ← →, { } (snippets), |, ~, /, -.
  - Each key is 36 pt tall (34 on the iPhone) and at least 40 pt wide (50 for three-letter keys), with radius 8 (7 on the iPhone), background `krKey` and shadow `keyShadow`.
  - ⌨ and { } use `tint` text.
  - **ctrl** latches: while on, its background is `tint` and its text `onTint`, and the next key releases it.
- **Keyboard hidden** (3a, 3c, 4c, 4e): the key row docks at the bottom above the home indicator, and the terminal takes the rest of the height. On the iPhone a 28 pt band in `krBg` sits under the row for the home indicator.
- **Keyboard shown** (3b, 3d, 4d, 4f): the system keyboard sits under the key row, and the key row is its input accessory view. The keyboard in the mock is only a stand-in for the system's (`kbBg`, `key`, `keySp`); use the real one.
- Tapping ⌨ toggles the keyboard. Tapping the terminal also shows it, as becoming first responder does.
- **iPhone terminal header**, 48 pt tall, background `chrome`:
  - Left: "‹ Hosts" in `tint`.
  - Centre: the title ("claude", 15 pt semibold) above "gpu-box · pane 1 of 2" (11 pt mono `sub`).
  - Right: the tab-count button. It is 28 pt with a 1.6 pt `text` border and a 9 pt `amber` dot when any tab waits. It opens the tab switcher (round 1 of `sdTerm.dc.html` in the project).

### 5. SFTP view (Mac and iPad: table; iPhone: list)

Background `bg`. 03-FILES.md §1 and 03-FILES.md §2 set the behaviour.

- **Path bar**, 52 pt tall, padding 0 20:
  - Breadcrumbs "gpu-box › home › stan": past steps in `sub`, the current folder in `tint` semibold.
  - On the right: a search field (220×32, placeholder "Search in stan") and a primary "↑ Upload" button.
- **Column header:** 11.5 pt `faint`. Columns are Name (flexible) | Permissions 120 | Size 80 | Modified 150, with 14 pt gaps.
- **Table:** a `card` surface with radius 12 and border `cardBd`. Rows are 44 pt tall, with 0.5 pt separators in `sep`.
  - **Folders:** a 26×20 icon in `folder` colour.
  - **Files:** an icon in `fileBg` with a 7.5 pt extension label (LOG, PNG, TXT).
  - Permissions in 11 pt mono `faint`; size and date in 12 pt `sub`.
  - A selected row has background `tintSoft` and its name in `tint`.
- **Transfer line** at the bottom: ↑, "IMG_2041.jpg → ~/Downloads", "3.1 of 4.8 MB · 64%", a 4 pt
  progress bar and **Cancel**. One line per transfer; a failed one shows why until it is dismissed
  (03-FILES.md §1).
- **iPhone:**
  - Large title "stan" with "gpu-box · /home/stan · 9 items" in 12 pt mono under it.
  - An inset grouped list: the icon, the name in 15.5 pt, and the permissions, size and date in 11 pt mono.
  - Upload (↑) and ••• are circular buttons in the navigation bar.
  - The transfer card sits under the list.

### 6. iPhone Hosts

- **Navigation bar:** "Edit" on the left, a circular "+" button on the right.
- **Title:** large title "Hosts", 34 pt bold, letter-spacing −0.02em.
- **Search field:** 36 pt tall, radius 10.
- **RUNNING:** an inset grouped list.
  - Each row: an 8 pt dot, the name in 16 pt semibold, the host and folder in 12 pt mono `sub`, and the state on the right.
  - The waiting row has background `amberSoft`.
- **HOSTS:** an inset grouped list. Each row has a 36 pt host tile with the keeper badge, the name in 16 pt, the subtitle in 12.5 pt and a chevron.
- **Tab bar**, 84 pt tall, background `chrome`, top border in `sep`. Tabs: Hosts, SFTP, Snippets, Settings. The active tab is `tint`, the others `faint`. An `amber` dot on Hosts means a shell is waiting.

---

## Interactions and state

| Trigger | Result |
|---|---|
| Sidebar toggle (header, Mac toolbar, iPad strip) | `sidebarOpen` toggles. In iPad portrait the sidebar overlays the content; tapping the dim closes it |
| Sidebar row | Selects it. Hosts or Running → Hosts view; SFTP → SFTP view. In iPad portrait the sidebar closes |
| Tab | Switches view: Hosts tab → Hosts; shell tabs → Terminal; SFTP tab → SFTP |
| Running card or row | Opens that shell's tab. If another device holds it, takes it over (KEEPER.md §2 TakenOver; 02-CONNECTIONS.md §3) |
| Host card | Connects; the first connection asks about keeping shells running there (02-CONNECTIONS.md §3) |
| Right-panel toggle | `panelOpen` toggles (Mac and iPad landscape) |
| Panel segment | `panel` = snippets, history or info |
| Snippet card | Expands to show the code and Run / Paste / Edit; one card open at a time |
| ⌨ key | Shows or hides the soft keyboard |
| ctrl key | Latches until the next key |
| iPhone "‹ Hosts" | Goes back to Hosts |

State per window: `sidebarOpen`, `selectedSidebarItem`, `activeTab`, `panelOpen`, `panel`, `expandedSnippet`, `keyboardShown` (iOS), `ctrlLatched`.

The data comes from what already exists in SDCore and TerminalKit: the host book, the keeper
descriptions (`spectashell-keeper list`), the Info frames, the shell integration marks and the sync
status (06-SYNC.md §1).

Animations: use the system's own for the sidebar, the sheets and the keyboard. The prototype has no custom animations.

## Design tokens

The colours are listed in `SdTermApp.dc.html` → `renderVals()` → `c`. Put them in an asset catalog
with a dark and a light appearance. **Automatic** follows the system (04-APP.md §3).

| Token | Dark | Light | Use |
|---|---|---|---|
| `bg` | `#121316` | `#f5f5f7` | content background (Hosts, SFTP) |
| `win` | `#16171a` | `#ffffff` | main column, iPad tab strip |
| `side` | `#1b1d21` | `#f0f0f2` | sidebar, right panel (on the Mac use the system sidebar material instead) |
| `sel` | `#2b2e34` | `#dedee3` | selected sidebar row, active iPad tab |
| `card` | `#1d1f23` | `#ffffff` | cards, grouped lists |
| `cardBd` | `#2a2d32` | `#e3e3e8` | card borders |
| `hover` | `rgba(255,255,255,.06)` | `rgba(0,0,0,.045)` | hover and press |
| `text` | `#ecedf0` | `#1d1d1f` | primary text |
| `sub` | `#9aa0aa` | `#6e6e73` | secondary text |
| `faint` | `#6e737c` | `#8e8e93` | tertiary text, section headings |
| `sep` | `#25282d` | `#e5e5ea` | separators |
| `chrome` | `#1a1c1f` | `#fbfbfc` | Mac toolbar, iPhone bars |
| `field` | `#24272c` | `#ececf0` | search fields, secondary buttons |
| `termBg` | `#141518` | `#fdfdfc` | terminal background (theme default) |
| `termFg` | `#d9dbe0` | `#26272b` | terminal text |
| `termDim` | `#7d828c` | `#8a8d93` | dim terminal text |
| `status` | `#101114` | `#f4f4f6` | status line |
| `tint` | `oklch(0.78 0.14 160)` ≈ `#4fd1a1` | `oklch(0.54 0.13 160)` ≈ `#14805c` | accent; "alive in a keeper" |
| `onTint` | `#062a1e` | `#ffffff` | text on `tint` |
| `tintSoft` | `tint` at 14% | `tint` at 11% | selected backgrounds |
| `amber` | `oklch(0.82 0.14 75)` ≈ `#f0b85a` | `oklch(0.60 0.15 62)` ≈ `#b4701a` | "waiting for you" |
| `amberBd` | amber at 50% | `oklch(0.66 0.15 65)` at 55% | waiting borders |
| `amberSoft` | amber at 8% | `oklch(0.75 0.14 75)` at 10% | waiting backgrounds |
| `red` | `oklch(0.72 0.15 25)` ≈ `#f07a6a` | `oklch(0.55 0.19 25)` ≈ `#c9352b` | failed command |
| `krBg` / `krKey` | `#1f2023` / `#34363b` | `#e7e8ec` / `#ffffff` | key row |
| `folder` | `oklch(0.62 0.11 245)` | `oklch(0.70 0.13 245)` | folder icon |
| `fileBg` | `#2c2e33` | `#eeeef1` | file icon |

The hex values are approximations; convert the oklch values exactly when you build.

**Host and group tile colours**, from a hue h per host:
- Dark: background `oklch(0.32 0.06 h)`, text `oklch(0.84 0.11 h)`.
- Light: background `oklch(0.93 0.045 h)`, text `oklch(0.45 0.12 h)`.
- Default hues per kind: ROUND3.md §2.3 (Linux 160, NAS 250, Router 30, Database 250, Raspberry Pi 30, Other 300, macOS gray). The colour picker offers 160, 250, 300, 30, 75, 200, 340 and gray.
- Mac hosts are gray: `#2c2e33` / `#c7c7cc` dark, `#e8e8ec` / `#48484d` light.
- A host's colour is the one 05-WINDOWS.md §1 puts in a tab's title and 06-SYNC.md §1 syncs.

**Two signal colours only:** `tint` means alive in a keeper; `amber` means waiting for the user
(04-APP.md §5). Don't add more status colours.

**Type:** SF Pro for the UI.

| Use | Size and weight |
|---|---|
| Large titles | 34 bold |
| Sidebar title | 20 bold |
| Mac toolbar title | 14 bold |
| Card titles | 14 semibold |
| Body and rows | 13–16 |
| Captions | 11–12.5 |

Monospace (SF Mono or D2Coding) for anything a terminal or a file system wrote: paths, commands, permissions, ports, previews.

| Use | Size |
|---|---|
| Terminal | 13 Mac, 13.5 iPad, 11.5 iPhone (04-APP.md §4: to be chosen on the device) |
| Status line | 11 (10.5 on the iPhone) |
| Previews | 9.5 |

**Radii:** Mac window 12; cards 12–14; buttons and fields 7–10; iPad tabs 10; key-row keys 7–8; tiles 9–10; small tiles 5.

**Spacing:** content padding 18–22; grid gaps 10–12; section gaps 22; sidebar padding 10.

## Assets

There are no images. Replace the icons with SF Symbols (see the sidebar table, and `server.rack`, `curlybraces`, `keyboard`, `keyboard.chevron.compact.down`, `square.on.square` for the tab count, `arrow.up.doc` for Upload). The host monograms are text. The fonts are SF Pro, SF Mono and D2Coding (already in the repo, §7.2).

## Not designed yet

See ROUND3.md, "Not designed yet".

## Files

- `ROUND3.md`: round 3's spec (current).
- `ROUND3_REQUESTS.md`: the request round 3 answers.
- `design/sdTerm v3.dc.html`: round 3's overview, filterable by section, theme and device.
- `design/SdTermApp3.dc.html`, `design/SdTermLib.dc.html`, `design/SdTermSheet.dc.html`: round 3's components.
- `design/sdTerm v2.dc.html`, `design/SdTermApp.dc.html`: round 2, the frames in the table above.
- `design/support.js`: the runtime the HTML files need to open in a browser. It is not part of the design.
