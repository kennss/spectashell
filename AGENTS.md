# AGENTS.md — working on sdTerm

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-12-16

Instructions for coding agents (and people) changing this repository. Read this first, then the
document for the part you touch. [`CLAUDE.md`](CLAUDE.md) only points here.

## What this is

sdTerm — shown to its users as **SpectaShell**, of the Specta family (Kennt, 2026-10-23) — is a
terminal for macOS, iPadOS and iOS, made from the terminal of
[SiliconDesk](https://github.com/kennss/SiliconDesk) (its built-in app sdterm). It reuses
SiliconDesk's design and code wherever they fit, and every decision it inherits keeps its evidence
in SiliconDesk's `Docs/apps/sdterm.md` and `Docs/SDTERM-2.md`. Read those before changing a part
that came from there.

The direction agreed with Kennt on 2026-10-23:

- **The emulator runs in the app.** SiliconDesk's Go emulator (`host/internal/term`) is built for
  Apple platforms and linked into the app, so there is one emulator, not a Go one and a Swift one.
  Anything that gives a byte stream can be a terminal: a plain SSH channel to any server, and the
  places a keeper runs.
- **The renderer draws frames.** The app's views apply frames of changed rows, history and cursor,
  as SiliconDesk's client does (its `PROTOCOL.md` §7.3), whether the frames come from the emulator
  in the app or, later, from a host. The views never parse terminal output.
- **The host is optional.** On a host that allows it, a small keeper (SiliconDesk's
  `host/internal/keeper`, protocol version 1 forever) holds the shell and its last output, so a
  shell outlives a dropped connection, a sleeping device and a quit app. A host without one still
  works over plain SSH.

Decided with Kennt on 2026-10-23, after the direction:

- **The app is called SpectaShell where the user sees it** — the Home Screen, the Dock, the menus,
  the windows, every sentence that names the app (`AppName.shown`, from the bundle's display name in
  `client/project.yml`). sdTerm stays the name of what depends on it: the code and its folders, the
  bundle id and iCloud container (a new one would start the synced data and the device key anew),
  the keepers' owner and `TERM_PROGRAM`. The repository is named after the product since it went
  public (Kennt, 2026-12-13): `kennss/spectashell`, beside the engine's `kennss/spectashell-keeper`,
  and its Go modules with it (`github.com/kennss/spectashell/core`, `…/relay`), since a module's
  path is its repository's. What a host holds is named after the product (Kennt, 2026-10-29, before
  any user but him had a keeper): the program `spectashell-keeper`, its folder
  `~/.local/share/spectashell`, the keepers' folder `/tmp/spectashell-<uid>`
  (`~/Library/Application Support/SpectaShell` on a Mac) and the variable that moves it,
  `SPECTASHELL_RUNTIME_DIR` (`SDTERM_RUNTIME_DIR` until 2026-11-01) — a developer reading their
  server should not meet a name the product does not have. It replaced `sdterm-keeper` and `sdterm`
  without a migration: the keepers then running were his. The device key's comment in hosts'
  authorized_keys is "SpectaShell on <device>" from 2026-10-24 (Kennt: the Add Key question shows
  it); keys put there before keep "sdTerm on …", and Add Key finds a key by itself, not its line, so
  none is added twice.

- **The Mac opens local shells, so the Mac app is distributed directly** (Developer ID,
  notarized, not sandboxed), as iTerm2 and Ghostty are: a sandboxed shell cannot reach the user's
  own files. The iPad and iPhone app goes out through the App Store and TestFlight, remote only.
- **The look is the platform's own.** Windows, tabs, menus and settings are native macOS, iPadOS
  and iOS; SiliconDesk's CDE colours stay as one of the terminal's colour schemes. The screens
  follow the design handoff in `Docs/design_handoff_sdterm_app/` — the platform's controls in
  sdTerm's own colours (04-APP.md §1).
- **The code is copied from SiliconDesk, not shared.** sdTerm takes the files it needs and they
  evolve here on their own; SiliconDesk is not changed for sdTerm. A bug fixed here that the
  SiliconDesk original also has is pointed out to Kennt, so he can decide about the other copy.
- **SSH is Go's** (`golang.org/x/crypto/ssh`, in the core), not SiliconDesk's Swift SSH, which has
  no RSA, keyboard-interactive, agent or jump hosts
  ([Docs/design/01-DESIGN.md](Docs/design/01-DESIGN.md) §3.1).
- **The host book, snippets, triggers and trusted host keys sync through iCloud** (CloudKit);
  device keys and passwords never do (06-SYNC.md §1).

The design is in [Docs/design](Docs/design), numbered in the order to read it:
[01-DESIGN.md](Docs/design/01-DESIGN.md), the whole in brief, then a document for each part —
[02-CONNECTIONS.md](Docs/design/02-CONNECTIONS.md), [03-FILES.md](Docs/design/03-FILES.md),
[04-APP.md](Docs/design/04-APP.md), [05-WINDOWS.md](Docs/design/05-WINDOWS.md),
[06-SYNC.md](Docs/design/06-SYNC.md), [07-TEAMS.md](Docs/design/07-TEAMS.md),
[08-PUSH.md](Docs/design/08-PUSH.md) and [09-LOOKS.md](Docs/design/09-LOOKS.md); read the section
for the part you change.

| Directory | What | Language |
|---|---|---|
| `engine/` | A Git submodule, its own repository `kennss/spectashell-keeper` (01-DESIGN.md §3.2): the terminal engine — the emulator (`term`), a terminal on a link with its frames and pacing (`termhost`), the keeper (`keeper`, its protocol in `engine/Docs/KEEPER.md`), shell integration (`shellinteg`), what runs in a shell (`paneinfo`), telnet; its messages in `proto/terminal/v1` — and the keeper program (`cmd/spectashell-keeper`, its packages in `host/`, its build `scripts/build-keeper.sh`) | Go |
| `relay/` | SpectaShell's push relay (Docs/design/08-PUSH.md): a container of its own on Calida Lab's droplet, between hosts and APNs; it imports the engine's push wire (`engine/host/pushwire`) and nothing of the core | Go |
| `core/` | The app layer's Go: SDCore's message layer (`internal/bus`), SSH (`internal/sshc`), the keeper's commands on a host over SSH (`internal/keeperssh`), its C interface (`cmd/sdcore`); its messages in `proto/sdterm/core/v1` | Go |
| `client/TerminalKit/` | The engine's Swift side: the terminal model and views, renderer, fonts, themes, find, links, key row | Swift 6 |
| `client/sdTermKit/` | The app layer's Swift below its interface: `SDCoreBridge` (SDCore.xcframework and its messages), `Layout` (windows, tabs, panes, saved), `Identity` (the device key), `Hosts` (the host book), `Snippets` (saved commands), `Triggers` (patterns in what shells print), `Sync` (iCloud, 06-SYNC.md §1), `Cloud` (a cloud's machines and their credentials, 06-SYNC.md §2), `HelpBook` (the user help as the Help page reads it, 04-APP.md §7), `Push` (notifications from hosts, 08-PUSH.md; the extension's too, so CryptoKit and Foundation alone) | Swift 6 |
| `client/sdTerm/` | The app: Mac and iOS targets, and their Notification Service Extension (`Notifications`, one source built for each) (XcodeGen, `client/project.yml`) | Swift 6 |
| `scripts/` | Builds (`build-core.sh`; the keeper's is `engine/scripts/build-keeper.sh`, run through `build-keepers.sh`, which signs the Mac's with the Developer ID), the Mac release (`release-mac.sh`, published as a GitHub release by `publish-mac.sh`) and the iOS upload (`release-ios.sh`, 01-DESIGN.md §8.2), checks (`check.sh`, `check-licences.py`, `check-doc-refs.py`), code generation (`gen-swift.sh`, `protoc-gen-swift.sh`, and the generators under **Generated files**), the website's manual, privacy and support pages and menu (`build-manual.py`) and its sitemap from the pages (`build-sitemap.py`), the website's recordings (`site-media/`, its README), and `take-from-silicondesk.py` | Shell, Python, Swift |
| `Docs/` | The design in `design/`, numbered in reading order: the whole in brief (`01-DESIGN.md`), then each part (`02-CONNECTIONS.md`, `03-FILES.md`, `04-APP.md`, `05-WINDOWS.md`, `06-SYNC.md`, `07-TEAMS.md`, `08-PUSH.md`, `09-LOOKS.md`); how people use a terminal (`USERS.md`); what the first eleven days built, measured (`ACHIEVEMENTS.md`); proposals under review (`TEAM-ACCOUNTS.md`); the user help (`help/`); the website's privacy policy and support page (`site/`) | Markdown |

## Build and test

Run the checks of every part you touched, and say which ones you ran. `scripts/check.sh` runs them
all but the Swift ones; `--client` adds those (a Mac with Xcode).

```sh
# A fresh clone: the engine is a submodule (01-DESIGN.md §3.2)
git submodule update --init

# Go (1.26+): the engine and the app layer
cd engine && go vet ./... && go test -race ./...
cd core && go vet ./... && go test -race ./...
cd relay && go vet ./... && go test -race ./...    # the push relay, against an APNs of its tests' own

# Swift: Xcode's toolchain, through xcrun — a `swift` found first on PATH (swiftly's) may not
# match the SDK
scripts/build-core.sh                       # SDCore.xcframework, needed by sdTermKit
cd client/TerminalKit && xcrun swift test
cd client/sdTermKit && xcrun swift test

# The app, and its tests (the app is their host; it opens nothing of the user's then, and keeps its
# files in a folder of the run's, never the user's Application Support — AppFolders.support)
cd client && xcodegen generate && xcodebuild -project sdTerm.xcodeproj -scheme sdTerm-macOS test

# The Mac app people download, only when Kennt calls a release: Developer ID, production iCloud and
# push, notarized and stapled, as .build/release-mac/SpectaShell-<version>-<build>.dmg (01-DESIGN.md §8.2).
# SKIP_NOTARIZE=1 builds and checks it without Apple's notary
scripts/release-mac.sh
# Then its GitHub release, tagged v<version>-<build>, whose DMG the site's buttons and the appcast
# point at; the appcast goes to the site after it, by hand
scripts/publish-mac.sh <notes.md>

# Walks through the screens on a real device, on that device's own data (they make one snippet or
# trigger and delete it; they cancel what restored tabs ask at launch): only when asked. The iPad's
# (PhaseTwoWalkthrough, PhaseThreeWalkthrough) on the iPad Pro M5 (Kennt, 2026-10-23) once no
# SiliconDesk UI test runs there; the iPhone's (PhoneWalkthrough) on the iPhone, unlocked, with
# Face ID for the device key. A team's (07-TEAMS.md §1), given what to look for in TEST_RUNNER_SDTERM_*:
# IPadTeamSyncWalkthrough on the owner's other iPad, IPadMemberWalkthrough and IPadWatchWalkthrough
# on a member's iPad of another Apple ID (Watch needs its Face ID), PhoneTeamWalkthrough on the
# owner's iPhone. Docs/USERS.md's patterns: UserPatternsWalkthrough on the M5, with
# TEST_RUNNER_SDTERM_HOST (user@address) and someone at it for Face ID. A page beside its shell:
# PagesWalkthrough on the M5, with TEST_RUNNER_SDTERM_HOST a host running ComfyUI on 8188, its
# shells kept. Their pictures are attachments:
# `xcrun xcresulttool export attachments --path <result> --output-path <folder>`
cd client && TEST_RUNNER_SDTERM_WALKTHROUGH=1 xcodebuild -project sdTerm.xcodeproj -scheme sdTerm-iOS \
  -destination 'id=<the iPad>' -allowProvisioningUpdates -resultBundlePath <result> test
```

Two things the build relies on, both learned the hard way:

- SDCore is built in each scheme's build pre-action, before Xcode plans the build. Built by a
  target, a build phase of the app (2026-10-23) or the `SDCore` aggregate target the app depends on
  (2026-10-25), it came too late: the Swift package that links it had already found it unchanged,
  so the app linked the previous core and, when its keepers changed, was left unsigned. Xcode
  ignores a pre-action's failure, so the `SDCore` target checks the framework (`build-core.sh
  --verify`) and fails the build when it was not current; build again then. A build without a
  scheme (`-target`) always gets that error after a Go change.
- The bundle's keepers are the "Bundle" phases' declared outputs, so the app is signed again when
  only they change.
- The keeper in the app bundle is replaced by a rename, never written over: a keeper running the
  old file is killed by the system at its next page-in (02-CONNECTIONS.md §1).
- The Mac's keeper is an app bundle signed by the Developer ID in every build, debug too
  (`scripts/build-keepers.sh`), so macOS keeps one privacy grant for it (02-CONNECTIONS.md §1). The
  keychain must be unlocked for it: over SSH, `security unlock-keychain` first, or codesign fails
  with errSecInternalComponent.

## Generated files

Generated files are committed, except build products (SDCore.xcframework, the keeper binary) and
the Xcode project. Never edit them by hand; change the source and regenerate.

| Generated | From | Command |
|---|---|---|
| `engine/gen/` | `engine/proto/` | `cd engine && go generate ./gen` (needs [buf](https://buf.build)) |
| `core/gen/` | `core/proto/` (imports the engine's) | `cd core && go generate ./gen` |
| `client/TerminalKit/Sources/TerminalKit/Generated/`, `client/sdTermKit/Sources/SDCoreBridge/Generated/` | `engine/proto/`, `core/proto/` | `scripts/gen-swift.sh` |
| `client/sdTerm.xcodeproj` (not committed) | `client/project.yml` | `cd client && xcodegen generate` |
| `client/sdTerm/{iOS,macOS}/Assets.xcassets/AppIcon.appiconset/` | `client/Icon/` (the designer's 1024-pixel pictures) | `xcrun swift scripts/make-app-icons.swift` |
| `client/sdTerm/Shared/HostIcons.xcassets/` | `scripts/make-host-icons.py` (the host kinds' icons, drawn there), `client/Icon/OS/` (the systems' logos) and `client/Icon/Providers/` (the clouds' logos), Simple Icons' | `scripts/make-host-icons.py` |
| `client/sdTerm/Shared/Generated/DeviceModels.swift` | Xcode's Simulator device types (each model's marketing name) | `scripts/make-device-names.py`, with each new Xcode |
| `client/TerminalKit/Sources/TerminalKit/Resources/Fonts/` (but D2Coding and the symbols font) | the fonts' releases, pinned by SHA-256 (09-LOOKS.md §3.1) | `scripts/fetch-fonts.py` |
| `client/TerminalKit/Sources/TerminalKit/Resources/Fonts/SpectaShellSymbols.ttf`, `SpectaShellSymbols-LICENSES.txt`, `scripts/make-symbols-font.review.txt` | Symbols Nerd Font Mono 3.5.1 and Font Awesome Free 6.5.1 and 7.3.1, pinned (09-LOOKS.md §3.7) | `scripts/make-symbols-font.py` (fontTools) |
| `client/TerminalKit/Sources/TerminalKit/Resources/Themes/` (the themes and `Licences/`), `client/TerminalKit/Sources/TerminalKit/Resources/Licences/manifest.json` | the themes' ports, pinned by commit and SHA-256 (09-LOOKS.md §4.2), SpectaShell's own themes (§4.4), and the bundled fonts' table | `scripts/make-themes.py` |
| `client/sdTerm/Shared/Generated/Libraries.json` | the Go modules linked into SDCore and the keeper, the Go runtime, and the Swift packages' pins, with their licence and NOTICE texts (09-LOOKS.md §8) | `scripts/make-notices.py` |

## Conventions

- **Every source file starts with a header**: file name, what it does, author, created and
  last-updated dates, and notes on its key types and variables (units, gotchas). Update the
  last-updated date whenever you edit a file. Follow SiliconDesk's form exactly:
  - Swift: `//  @file`, `@description`, `@author`, `@company`, `@created`, `@lastUpdated`, then
    notes.
  - Go, shell, TOML, proto: `// name.go` (or `#`), `Author:`, `Created: … · Last updated: …`,
    `Purpose:`, `Notes:`.
  - Markdown documents: see **Writing documents** below.
- **Code taken from SiliconDesk keeps its history.** Its header keeps its created date and its
  notes, and its notes name the SiliconDesk file it came from. Its design decisions are not
  re-argued here without new evidence.
- **English everywhere in code**: identifiers, comments, strings, UI text.
- **Write like the surrounding code**: its naming, its comment density, its idioms. Comments say
  why, in full sentences.
- **No technical debt.** Fix the cause, not the symptom; no "for now" workarounds. If a quick fix
  exists that would have to be redone later, mention it and do the durable one.
- **Debug from evidence.** Read the code, the logs and the data before changing anything; confirm
  the cause, then fix it, with a test that fails without the fix where that is possible.
- **Tests are not flaky.** Never wait on a wall-clock deadline for work you can await directly; a
  test that fails one run in N is a bug to find, in the test or in the code.
- **The user help's one source is `Docs/help`.** The website's manual is made from it by
  `scripts/build-manual.py`, never edited there (04-APP.md §7).
- **Documentation moves with the code.** A change to behaviour updates the documents it
  contradicts, in the same change. A design decision is written down with its evidence, so the next
  change starts from what was learned.
- **Writing documents.** Every Markdown document has the same shape.
  - Line 1 is the title, `# Name` or `# Name — what it is`; line 3 is
    `> Author: Kennt Kim · Created: YYYY-MM-DD · Last updated: YYYY-MM-DD`. A status or note
    follows in the same quote after a `>` line of its own. A generated document says instead which
    file and script it is generated from, and is never edited by hand.
  - Design documents and references number their sections, `## 3. Title` and `### 3.2 Title`;
    entries named after code are not numbered. Short pages (READMEs, `AGENTS.md`) are not
    numbered.
  - Prose is wrapped at 100 columns. Tables, code blocks and diagrams are not; a line may run
    longer only where it cannot break (a long link or path at its start). A code span is never
    broken across lines.
  - Lists use `-`; every code block names its language (`text` for diagrams and output).
  - Dates are ISO (2026-10-23). Cross-references name the document and section
    (`PROTOCOL.md §7.3`); a bare `§7.3` means the document it is written in.
  - Each design decision is a paragraph that opens with the decision in bold.
- **The engine depends on nothing above it.** The terminal engine (`engine/`, `client/TerminalKit/`)
  knows neither sdTerm's app layer nor SiliconDesk: no imports of them, no names from them, no
  protocol of theirs. Everything depends on the engine, never the reverse, so it can be taken out
  whole (01-DESIGN.md §3.2; it is not sold on its own, Kennt 2026-10-29). A link to a shell is the
  engine's `Link` interface; the keeper's protocol is the engine's own (`engine/Docs/KEEPER.md`).
  The keeper program (`engine/host/`, `engine/cmd/spectashell-keeper`) may name sdTerm and
  SpectaShell; nothing else in the engine imports it.
- **The engine is a public repository.** `engine/` is the submodule `kennss/spectashell-keeper`,
  public under Apache 2.0 since 2026-11-02 (Kennt; planned on 2026-10-29 for the public beta, made
  public sooner): no real machine, address, user name or key goes into it — examples only
  (`example.com`, `/home/sam`) — and it holds nothing a host does not run; SSH and the rest of the
  app stay in `core/`. A change to it is committed there first, then here with the submodule's new
  commit (01-DESIGN.md §3.2).
- **Permissive licences only.** Every dependency is MIT, BSD, Apache 2.0, ISC, zlib or public domain
  (fonts: SIL OFL 1.1); never GPL, LGPL, AGPL, SSPL or no-selling terms, and nothing without a
  licence. Adding one adds its licence to the list in 01-DESIGN.md §8.1 in the same commit, and
  `scripts/check-licences.py` must pass. Code from GPL projects (kitty, iTerm2) is never copied;
  their behaviour may be followed. sdTerm's own code is under the GPL, version 3
  ([LICENSE](LICENSE)), and stays all Calida Lab's so it can go out on the App Store too: a pull
  request is a proposal, and its change is written here anew with credit, never merged as it came
  ([CONTRIBUTING.md](CONTRIBUTING.md), 01-DESIGN.md §8.1).
- **Security.** sdTerm runs no network service of its own but one — the push relay, Calida Lab's,
  used only by devices and hosts that turned notifications on, which cannot read them
  (08-PUSH.md) — and the app and the keeper still listen on nothing: a host is reached over the
  user's SSH login, and a keeper's socket stays private to the user (0700). Nothing secret is
  written to disk in the clear or leaves the device it was made on, but for two that go only to the
  user's own iCloud Keychain: a cloud's credentials (06-SYNC.md §2) and push's withdrawal key, which
  can only turn a device's notifications off (08-PUSH.md §3.1).

## Git

- Commit straight to `main`; there are no branches or pull requests.
- Commit messages: `<area>: <what changed>`, then a body that says why.
- No AI co-author trailers or "generated with" lines in commits.
- Commit, push and release only when Kennt asks; they are separate steps.
- Never commit secrets, personal data, or machine-specific settings.
