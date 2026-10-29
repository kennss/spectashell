# sdTerm

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-10-30
>
> The app is shown to its users as **SpectaShell**, of the Specta family; sdTerm is the name of
> the code ([AGENTS.md](AGENTS.md)).

A terminal for the Mac, the iPad and the iPhone, made from SiliconDesk's sdterm. On the Mac it opens
local shells; anywhere it reaches any machine over SSH; and on a machine where it may put its small
keeper, a shell outlives a dropped connection, a sleeping device and the app being quit or updated.
A group of hosts can be shared with a team through iCloud, and a teammate can watch a shell or take
its keyboard.

- The design, and the decisions behind it: [Docs/DESIGN.md](Docs/DESIGN.md), and for each part
  [connections](Docs/CONNECTIONS.md), [files](Docs/FILES.md), [windows](Docs/WINDOWS.md),
  [the app](Docs/APP.md), [sync](Docs/SYNC.md) and [teams](Docs/TEAMS.md)
- The terminal engine and the keeper put on hosts — a submodule, its own repository,
  `kennss/spectashell-keeper`: [engine/README.md](engine/README.md); its protocol,
  [engine/Docs/KEEPER.md](engine/Docs/KEEPER.md)
- How people use a terminal, and what SpectaShell does for each: [Docs/USERS.md](Docs/USERS.md)
- Proposed, for review: a team's members on accounts of their own,
  [Docs/TEAM-ACCOUNTS.md](Docs/TEAM-ACCOUNTS.md)
- Working on it — layout, building, testing, conventions: [AGENTS.md](AGENTS.md)

Calida Lab. All rights reserved.
