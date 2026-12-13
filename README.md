# sdTerm

> Author: Kennt Kim · Created: 2026-10-23 · Last updated: 2026-12-13
>
> The app is shown to its users as **SpectaShell**, of the Specta family; sdTerm is the name of
> the code ([AGENTS.md](AGENTS.md)).

A terminal for the Mac, the iPad and the iPhone, made from SiliconDesk's sdterm. On the Mac it opens
local shells; anywhere it reaches any machine over SSH; and on a machine where it may put its small
keeper, a shell outlives a dropped connection, a sleeping device and the app being quit or updated.
A group of hosts can be shared with a team through iCloud, and a teammate can watch a shell or take
its keyboard.

- The design, and the decisions behind it, in [Docs/design](Docs/design), numbered in reading
  order: [the whole in brief](Docs/design/01-DESIGN.md), then
  [connections](Docs/design/02-CONNECTIONS.md), [files](Docs/design/03-FILES.md),
  [the app](Docs/design/04-APP.md), [windows](Docs/design/05-WINDOWS.md),
  [sync](Docs/design/06-SYNC.md) and [teams](Docs/design/07-TEAMS.md)
- The terminal engine and the keeper put on hosts — a submodule, its own repository,
  `kennss/spectashell-keeper`: [engine/README.md](engine/README.md); its protocol,
  [engine/Docs/KEEPER.md](engine/Docs/KEEPER.md)
- How people use a terminal, and what SpectaShell does for each: [Docs/USERS.md](Docs/USERS.md)
- Proposed, for review: a team's members on accounts of their own,
  [Docs/TEAM-ACCOUNTS.md](Docs/TEAM-ACCOUNTS.md)
- Working on it — layout, building, testing, conventions: [AGENTS.md](AGENTS.md)

## Licence

SpectaShell is free software under the GNU General Public License, version 3 ([LICENSE](LICENSE)).
Copyright 2026 Calida Lab. The engine and the keeper (`engine/`, `kennss/spectashell-keeper`) are
under the Apache License 2.0, in their own repository. Issues are welcome; pull requests are read as
proposals ([CONTRIBUTING.md](CONTRIBUTING.md)).
