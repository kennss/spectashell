# Windows — desks, panes, tabs and pages

> Author: Kennt Kim · Created: 2026-10-30 · Last updated: 2026-11-13
>
> Part of SpectaShell's design, [01-DESIGN.md](01-DESIGN.md) §6, moved out of it on 2026-10-30 as
> it was; each decision keeps its date. Sections of other documents are named with them
> (`01-DESIGN.md §3.2`); a bare `§2` is this document's.

## 1. Windows, tabs and panes

The model is sdterm's: a window holds tabs, a tab holds panes split side by side or stacked, each
pane a terminal. Its rules come with it from `layout.go`: a new tab or split starts in the folder of
the pane in use (OSC 7); a split goes next to that pane, inside its split when the axis matches;
when a pane closes, the one before it takes the keyboard; a shell that exits with 0 closes its
pane, any other end keeps it with a line saying why; the layout is saved at every change, not at
quit. The model is the app's, in Swift, since the platform's windows and tabs hold it; the code of
`layout.go` is the reference, not copied.

**A window holds desks, a desk panes, a pane tabs** (Kennt, 2026-10-29, after a brainstorm: tabs in
each pane, as cmux has them, and the window's tabs as CDE's desks). What the window's strip holds
is a desk — "New Desk", "Close Desk", "Rename Desk…" — a place to work on one thing; its panes are
split as before, and each pane may hold several tabs, shells and pages, one shown, the others kept
with their handles, alive. Every pane has a thin bar of its tabs (`PaneTabs.swift`), with one tab
too: the first build drew it from two tabs on, and Kennt did not see it was there ("each split gets
its tabs, as in cmux"). Each tab is named by what it shows — a shell by the program in front or, at
its prompt, its folder; a page by its title — with the amber dot of one that waits, and Rename Tab…
and Close Tab in its menu. The bar's right end has the pane's own buttons, New Tab, the globe (a
port of its shell, or the web, as a tab of the pane) and the two splits; each first makes its pane
the one in use. Until then the splits and the globe were the desk strip's, about whichever pane was
in use, which a desk of several panes left the user to guess. The tree keeps the tab shown
of each pane as its leaf, and the desk the rest (`TabModel.stacks`), so splitting, resizing and
Equalize Splits are untouched; a pane of tabs is saved with its tabs and the one shown
(`SavedPane.tabs`, `selected`, `tabName`), and a layout from before reads a tab a pane.
- *Keys:* New Tab (Command-T) adds a shell as a tab of the pane in use, New Desk (Shift-Command-T)
  a desk; Close Tab (Command-W) closes the tab in use, its pane with its last, Close Desk
  (Option-Command-W) the desk; Select Next and Previous Desk keep Shift-Command-] and [, and
  Command-1 to 9 show a desk by number; Select Next and Previous Tab are Control-Tab and
  Control-Shift-Tab, round the pane in use's tabs.
- *Pages as tabs on the iPad and iPhone:* a page opened from a shell is a tab of the shell's pane
  there, so the shell and its page each take the whole width in turn — what the iPad lacked for
  working on a web service (Kennt, 2026-10-27); the Mac, wide enough, keeps it in a pane beside.
- *A desk is named after its first shell,* "host · folder" (`GPU Box · sdTerm`, the host's home not
  said; a local shell by its folder), so its name stays as the pane in use moves; until then it was
  the pane in use's host, or a local program's title.
- *Turned down:* the desks as a list in the sidebar, cmux's workspaces: the sidebar holds the app's
  pages, and an iPad held upright hides it, so moving between desks would take opening it each time.
  Windows and desks do not sync between devices (06-SYNC.md §1), so the deeper layout is this
  device's file only.

**Tabs and desks move by dragging, as in cmux** (Kennt, 2026-10-30: "in cmux each tab could be
dragged to move it"). Until then nothing moved once opened: a shell stayed in the pane and desk it
was opened in.
- *A pane's tab* is dragged from its pane's bar (`PaneTabs.swift`). Dropped on a bar, it becomes a
  tab of that pane, before the tab it is dropped on, or last on the bar's empty end — the same bar
  to reorder, another pane's to move it. Dropped on a pane, it splits it: a quarter of the pane's
  width or height from an edge, beside it on that side, as Split does but on any side; nearer the
  middle, a tab of it. Dropped on a desk in the strip, it becomes a tab of that desk's pane in use;
  on the strip's empty end, a desk of its own. The pane it is dropped where it shows its place
  while the drag is over it.
- *A pane whole*, with its tabs, is dragged by the grip at the start of its bar or the bar's empty
  part (`PaneDragItem.Kind.whole`; Kennt, 2026-10-30: "a new pane keeps appearing — sometimes I
  want one, sometimes only to move one"; a tab's drag could only split off or join). On another
  pane's middle the two change places in their desk (`TabModel.swap`), so nothing is made or
  lost; from another desk its tabs join that pane. Near a side it moves there; on a bar or a desk,
  its tabs join that pane; on the strip's end, it is a desk. The mark over the pane under a drag
  says what a drop would do (`PaneDropResult`: New Split, Add as Tab, Move Here, Swap, Add as
  Tabs), and a drop that would do nothing is not marked. The ⋯ menu's Swap with Previous Pane and
  Next Pane do the same without a drag, which the iPad's finger needs most.
- *A desk* is dragged from the strip: dropped on another desk, it goes before it; on the strip's
  empty end, last. On the Mac it may go to another window's strip, as one process holds every
  window; so may an iPad's to another window of the app.
- *What moves is the pane, alive:* its shell, its connection and its keeper stay as they were, and
  nothing is hung up. A desk left with no shell closes, its pages with it, as Close does; a desk
  left empty goes. The pane moved takes the keyboard, and its desk comes to the front.
- *The drag is the app's own* (`ai.calidalab.sdterm.pane`, the process's only, as a file's
  `host-item` is), so a pane dropped on a terminal is not pasted into it as text, and another app
  sees nothing. What is dragged is read from the drag the app started (`PaneDrag.current`), not
  loaded from the item, which comes only asynchronously, after the pane under the drag has had to
  say where it would go. The type is declared an item, not data (`public.item`): declared as data,
  it was taken by a remote shell's pane, which takes any data dropped on it to upload, so a pane
  dropped on another could not split it, and panes could be moved only by their bars (Kennt,
  2026-10-30).
- *On the Mac a pane takes a drop through a layer over it, there only while a drag of the app's is
  on its way* (`PaneDragging`, until the mouse button is up). SwiftUI's drop place is a view of its
  own behind the pane's content, and AppKit gives a drag to the frontmost view under the pointer
  that takes drags of any kind: WKWebView takes many, so a drop on a page's pane never came (tried
  2026-10-30 by posted mouse events in a window of a web view, a plain view and a SwiftUI view).
  A layer there always would take, the same way, a file dropped on a terminal to send it, or on a
  page; tried, it did.
- *The iPhone* moves desks only, in its switcher: it shows one pane at a time and has no bars to
  drop on.
- *Turned down:* dropping a desk on a pane to merge it into that desk, which cmux does not do
  either — a desk merges from its menu instead (below); a drag out of every window into a new
  one, which the strip gave up with the system's tabs (§1, the Mac's tabs).

**A tab goes out to a desk of its own with a button, and a desk merges into another from its
menu** (Kennt, 2026-10-30: a desk from another device opens whole, and is taken apart and put
together again where it opened). On the iPad a drag starts with a touch and hold, which the tab's
menu shares; a button is found.
- *Move to New Desk* — a button of the pane bar (a plain rectangle; Zoom Pane, where a desk offers
  it, is the last), and the pane's menu — puts
  the tab shown into a desk of its own, just after its desk (`WindowModel.moveToNewDesk`). It is
  offered while the desk holds another tab.
- *Merge Into ▸* — in a desk's menu, in the strip and the iPhone's switcher — lists the window's
  other desks, those whose first shell is on the same host first, then the rest in the strip's
  order: shells of several hosts on one desk is common (the Mac's beside a GPU box's), as a drag
  allows already. The desk's columns go to the right of the other's — a desk side by side is its
  columns, any other one column — each desk's width its share of the columns, so a column keeps
  its width (`RestoredTab.merging`); then the iPad fits it to the window as a desk from another
  device is fitted (40 columns a pane, the rest tabs; below), and closes the sidebar. The Mac and
  the iPhone keep it whole: the Mac's splits keep no minimum, and the iPhone shows a desk's panes
  one at a time. Nothing is hung up.

**A pane is zoomed by hand, never by itself** (Kennt, 2026-10-30). Zoom Pane — Shift-Command-Return,
iTerm2's key for its Maximize Pane; the pane bar's last button; a double-click on the bar's empty
part, as a Mac window's title bar zooms it; the ⋯ menu — draws the pane in use alone over the desk,
and again shows them all. The desk's tree is not changed (`TabModel.shownTree`), so what its shells
tell their keepers, Merge Into and Move to New Desk are as before; the panes behind keep running and
keep their size, as a pane's tabs behind do, and the zoom is not saved. Another pane taking the
keyboard — from Running, a notice, a split — ends it, as tmux's zoom ends; the pane's own tabs keep
it. The desk's pill shows the arrows while it lasts. The iPhone's layout has none: it shows one pane
at a time already.
- *Turned down:* zooming the pane in use by itself when the iPad is upright or a pane narrower
  than 40 columns, as the iPhone shows one pane at a time: it would hide a page or a server's pane
  the user works beside, and a desk opened from another device is fitted already (below).

**A desk of several shells is told to their keepers, and another device opens it whole from
Running** (Kennt, 2026-10-30: three panes split on the Mac came to the iPad as three cards, and
nothing put them back side by side). Each device still lays out its own windows; what is new is a
way to take another device's desk on purpose, never one that follows by itself.
- *Where it is kept:* in each of the desk's shells' keepers, as their `arrangement`
  (`engine/Docs/KEEPER.md §3`): the desk's id, the device's name, when it last changed, and its
  panes as the layout saves them, by keeper id, its pages left out (`SharedArrangement`). The desk
  is where its shells are, so it ends with them, needs no iCloud record, and reaches whichever
  device lists those keepers — a teammate's included, as Running already shows them the shells.
  A keeper started by a build from before reads Meta into its own fields and drops this one
  (`keeper.go`, its Meta frame), so a shell kept since then is in no desk until it is started
  again; keepers outlive builds, and nothing can teach a running one a field.
- *When it is written:* with the layout, at every change, for a desk of two shells or more, and
  only by the device that started each shell (`started_by`, `engine/Docs/KEEPER.md §3`; Kennt,
  2026-10-30). Another device that opens the desk, takes a pane out or merges it into a desk of
  its own leaves the starter's desk as it was, so Running offers it as it was laid out where its
  shells began. *Evidence:* until then the device holding the shells wrote, and the M5 iPad, having
  opened one of the Mac's three shells alone and the other two as a desk, wrote its own desk of two
  over the Mac's: the card read "2 shells · Open as on iPad Pro 11-inch (M5)". A desk of one writes
  nothing. The time changes only when the desk does, and a keeper is written only when what it
  holds differs, so a save with nothing new writes nothing. A shell watched writes nothing
  (07-TEAMS.md §1), nor a shell whose keeper does not say who started it.
- *How a device reads it:* the shells kept elsewhere that carry one desk's id form that desk, the
  newest of their copies saying which: a shell whose own copy is older and not in the newest was
  moved out of it. A desk of two shells or more is a card at the top of its machine's line in
  Running (`RunningDeskCard`): its panes drawn as they were split, each its shell's last lines,
  above its name — the user's, else its first shell's folder, else "Desk" — over "3 shells · claude,
  zsh, python3", and "Open as on MacBook Pro" (`HostsView.swift`). Its shells have no cards of their
  own (Kennt, 2026-10-30: a card of the desk above a card of each shell said them twice); one is
  taken out of the desk once it is open (Move to New Desk, above). A desk of several shells of
  this device's own windows is a card too, first, "Show Desk" bringing it to the front
  (`RunningShells.desksHere`): the desk opened from another device's card, taken apart and merged
  again on the M5 iPad, came back to Running as three cards. Its shells another device took over
  from its panes are still this device's desk, "Take Back" taking each back in the pane it left
  (`RunningShell.takenFrom`), as a single shell's card does: the Mac's own desk, taken over by the
  iPad, read "Open as on MacBook Pro" on the Mac and opened a second desk beside the first
  (Kennt, 2026-10-30). A card is two of the page's columns
  wide and a tall card high, its panes in what is left above its name: across the Mac's whole
  page, a desk of three was far larger than anything beside it.
- *How it opens:* its shells not open here are taken over, as their cards' taps do, into one new
  desk built as the layout restores one (`SavedTab.restore`); shells open here already stay where
  they are, and ended ones are left out. Where the window is too small for a pane to keep 40
  columns and 12 rows, the smallest pane of that split leaves it, again until all fit, and each
  pane that left becomes a tab of the pane before it in reading order — after it, for the first —
  so the desk stays one (`RestoredTab.fitted`; Kennt, 2026-10-30: "what does not fit goes to
  tabs"). The first build kept 60 columns and opened each pane that left as a desk of its own: the
  Mac's three panes came to the M5 iPad's 131 columns as three desks, the desk lost. The iPhone
  opens it whole, as it shows a desk's panes one at a time, a swipe apart (`PhoneTerminal.swift`).
  The room is the window's own at that moment, in the user's font; on the iPad its whole width,
  less the right-hand panel when it is open, as a desk of several panes closes the sidebar.
- *Turned down:* syncing desks through iCloud, a record that outlives its shells and needs a
  schema of its own for what the keepers can hold; and opening another device's desk by itself,
  which would undo the decision above that each device lays out its own windows.
- *Pages stay on the device that opened them* (Kennt, 2026-11-02, after a page opened on the iPad
  beside the Mac's shells did not come back to the Mac with Take Back, nor did a shell the iPad
  split off; the Mac merges those itself when it wants them). A page that followed would bring its
  address and nothing else: its cookies and logins are this device's, in its host's store (§2), so
  it would most often open at a login, without its scroll or what was typed. Opening it again
  takes two taps on the Mac, the globe listing the ports its shell listens on. And the keepers
  would hold what the user browses, on the host and before a teammate watching the shell, where
  now they hold only how the panes are split: a field of the keeper's Meta, the Security page and
  `engine/Docs/KEEPER.md` changed for that. *Turned down for now:* port pages following as their
  port and path, pages of the web left out. Worth weighing again if agents' `page open` (§3) makes
  opening them by hand a chore; nothing built today stands in its way.

- **The Mac's tabs are the iPad's: one strip of the app's own, in the title bar's row** (Kennt,
  2026-10-25: "the Mac design is cluttered — tidy it into traditional tabs", beside Termius's one
  row and the iPad's strip). A window holds its tabs as the iPad's does (`WindowModel`, shared): the
  sidebar's page first, then a pill per terminal tab with its host's tile, title and marks, then
  "+", and at the right, while a desk is in front, the ⋯ menu of the pane in use (`PaneMenu`: Rename
  Desk…, Send File to Host… — and Send Photo to Host… on the iPad and iPhone — Open Folder in SFTP,
  Find…, Zoom Pane, Equalize Splits, Swap with Previous and Next Pane, Move to New Desk, a serial
  console's Release Port, Reopen Port and Send Break, Close Tab and End Shell), then the bell of the
  notices (04-APP.md §5) and the side panel's toggle (`WindowTabStrip`, sized by `TabStripMetrics`:
  52 points high on both, the Mac's pills 32 points, the iPad's 36). The splits were the strip's,
  one click each as cmux has them; since the desks (§1, above) they are each pane's own, in its
  bar. The Mac had no ⋯ menu until Kennt asked for the iPad's (2026-10-25). The tab in
  front shows its close button, the others theirs under the pointer; the strip's empty space moves
  the window, and its first click in a window behind acts as well as bringing it forward. The
  sidebar's toggle is in its header, beside the traffic lights, and first in the strip while the
  sidebar is closed; the sidebar's edge is drawn, a line of the cards' border colour, since a
  terminal's colour scheme may be near the sidebar's (Kennt, 2026-10-25: "the two cannot be told
  apart"). The keys are those of the desks (§1, above): Command-T a tab, Command-W closes it,
  Option-Command-W the desk, Shift-Command-W the window, which asks first when it holds a shell;
  with the page in front the Mac turns off what acts on a pane (`validateMenuItem`), and the iPad
  its menu's split, Close Tab, Close Desk, Rename Desk and tab keys, while the model's split and
  Close Tab do nothing then (`WindowModel.deskInFront`): until 2026-11-02 the iPad's changed the
  desk hidden behind the page. Shift-Command-]
  and [ go round the strip, the page counting as its first, on the iPad too; Command-1 to 9 count
  the desks alone.
  Each window is one `NSWindow` (`MacChrome.tabbedWindow`, `MacWindowController`) with a transparent
  title bar whose title is not drawn but still set, for the Window menu and Mission Control, and an
  empty unified toolbar: it makes the title bar 52 points high with the traffic lights in its
  middle, the strip's row (Kennt, 2026-10-25: at the traffic lights' own 32 points the tabs sat too
  close to the top), and with nothing in it the clicks there reach the strip (`WindowTabsTests`, and
  a real click on the strip's sidebar toggle). Evidence, from prototypes on macOS 27: the system's
  tab bar cannot be hidden while a window has two tabs, so it could not give way to a strip; a
  toolbar item sits on glass and does not fill the row, and the title stayed; moving the traffic
  lights by hand into a taller row was undone by AppKit at every resize, which lays the title bar
  out at its own height again. The first prototypes found a strip under a toolbar getting no clicks;
  that was the scroll edge below, not the toolbar: the sidebar's and content's SwiftUI take no safe
  area from the title bar (`safeAreaRegions = []`, `MacChrome.split`'s `underTitlebar`), since with
  it a page's scroll view reached up under the strip and its scroll edge backdrop covered the strip
  and the sidebar's header (found in the window's view tree). In full screen the toolbar hides with
  the menu bar (`MacChrome.fullScreenOptions`, `.autoHideToolbar`) and the strip leaves no room for
  the traffic lights, which are not in the window there. *Bug fixed (2026-11-13):* in full screen
  the strip was gone under an empty grey band and the panes' bars were cut at their top — AppKit
  moves the title bar and toolbar into a window of their own, `NSToolbarFullScreenWindow`, 66 points
  over the content's top, which drew its backdrop and took the clicks there; hidden, it slides down
  only with the menu bar, as Safari's. *Evidence:* the window at the strip's row in full screen was
  that one; `MacWindowsTests.inFullScreenNothingCoversTheStrip` fails without the option. The
  empty toolbar is hidden while the window is in full screen, so the title bar that comes down with
  the menu bar is a plain one, 32 points, not 66 (Kennt, 2026-11-13: "too thick", beside
  Terminal's); it is shown again once the window is out — set as the window leaves, AppKit undid it
  and the windowed row stayed 32 points. The same test measures both.
  *Given up* with the system's tabs: Merge All Windows and dragging a tab out into a window of its
  own. *Turned down on 2026-10-23,
  then taken:* a strip of sdTerm's own "would have to rebuild all of that, as iTerm2's does" — what
  it rebuilt is the tab model the iPad already had. Windows are AppKit's (`NSWindow`), which give
  sdTerm the first responder and restoration directly. *Why AppKit and not SwiftUI's `WindowGroup`:*
  SiliconDesk hit SwiftUI saving window frames under a per-build key, and a terminal needs exact
  control of which view holds the keyboard (sdterm.md §2.4).
- **The iPad's windows are scenes**, and since iPadOS has no window tabs, a window shows its own
  tab strip, the same as the Mac's.
- **An iPad window closed for good leaves its shells to their keepers** (Kennt, 2026-10-26).
  Closing a window means removing its scene in the app switcher, or Close Window. Its shells are
  detached, as when the app quits, so another device or a later window can take them; a shell with
  no keeper ends, as nothing can keep it. The window is forgotten, here and in the saved layout.
  The system names the closed scene session, not the window, and may do so only at the next
  launch, so each window saves the scene it lives in. Before this, a closed scene's window stayed
  in memory with its connections until the app quit, and in the saved layout for good.
- **Close ends only a shell this device started; End Shell ends any** (Kennt, 2026-10-30). Closing
  a tab, a desk or a Mac window ends each shell this device started, as before, and leaves a shell
  another device started to its keeper, for that device to take back (`TerminalSession.dismiss`).
  End Shell — in the pane's menu, a tab's menu and the Shell menu, and End Shells in a desk's —
  ends it; it is offered only where Close would not, so for a shell this device started there is
  one way, Close. The keeper keeps who started it (`started_by`, `engine/Docs/KEEPER.md §3`),
  given at its start and never changed by a client; a keeper that does not say, started before, is
  taken as another device's, as ending a shell is what cannot be undone. *Evidence (2026-10-30):*
  Kennt opened on the M5 iPad the Mac's desk of three shells, closed the iPad's desks, and the
  Mac's four shells ended — their keepers' ends say "closed by iPad Pro 11-inch (M5)".
  *Turned down:* asking at every Close (a question each time for the common case), and Close never
  ending a keeper's shell (a shell started here would then outlive every Close).
- **Panes** are laid out by one SwiftUI split view on both platforms, the terminal views inside it
  as representables, as in SiliconDesk; dividers drag. Each split keeps its children's shares of its
  length, saved with the layout, so a divider dragged stays where it was put across launches —
  SiliconDesk gave every child an equal share (`client/sdTermKit/Sources/Layout`). A divider's
  handle lies over the panes, centred on its line — 10 points wide on the Mac, 22 for a finger — and
  its resize pointer is set again as the pointer moves over it (Kennt, 2026-10-27: the pointer came
  and went): laid in the line's place, the pane after it covered half of it, and the terminal
  beneath, which sets the arrow as the pointer leaves it, now and then took the pointer from one
  pushed on entering.
- **Equalize Splits gives every split of the tab in front equal shares, level by level; a divider
  double-clicked evens the two panes beside it** (a review of 2026-10-27; `PaneTree.equalized`,
  `SplitShares.evened`). Shell ▸ Equalize Splits, Control-Command-= (Ghostty's key for it), on the
  Mac and in the iPad's Shell menu, and in the ⋯ menu of both. Level by level, as each split is a
  layout of its own: a pane beside a split of two keeps half, the two share the other half — not a
  third each, which would make every pane equal by moving dividers the user did not ask about. Both
  go through the tab's tree as a drag does: each pane is drawn at its new size, which goes to its
  program (the keeper's terminal is resized, the program signalled; a full-screen one redraws at the
  new size, `TestAShellInAKeeperIsToldItsNewSize`, `TestAFullScreenProgramRedrawsAtItsNewSize`), and
  the shares are saved with the layout and restored at the next launch. They stay on the device, as
  windows and tabs do (06-SYNC.md §1): another device lays its own window out at its own size. On
  the Mac a divider's double-click is its drag's own click, counted by AppKit at the user's
  double-click speed (`NSEvent.clickCount`), so the two never compete for a click; on the iPad a
  double tap. Checked on the Mac that day, five local shells with `top` in one: Equalize Splits from
  the Shell menu and the ⋯ menu evened them, `top` redrew at its new width, a divider double-clicked
  evened its two panes only, and the layout came back as it was after a relaunch.
- **A run of resizes reaches the program as its first and its last** (Kennt, 2026-11-02;
  `Terminal.Resize` in `engine/termhost/termhost.go`). A pane that grows or shrinks over an
  animation asks for a new size at each frame: the iPad's side panel, made to slide in as the
  Mac's does that day, told a shell twelve sizes in a quarter of a second (100 to 74 columns, in
  the simulator's log), and a Mac window dragged larger, or its inspector opening, does the same.
  Claude Code on a host redraws its whole conversation at each, 100 to 260 ms apiece (the
  iPhone's measure of 2026-10-31). So the first resize goes at once — a split, Equalize Splits, a
  bigger font are still one, felt at once — and those that follow within 100 ms wait until none
  has come for that long, when the last is sent. The screen keeps its size while they wait, as the
  program does, so the two never disagree; the pane drawn wider or narrower than its screen for
  that moment is the price. kitty waits the same way (`resize_debounce_time`, 0.1 s), its
  behaviour followed, not its code
  (`TestResizesOneAfterAnotherReachTheProgramAsTheFirstAndTheLast`).
- **The iPhone shows one pane at a time.** A desk with splits shows the pane in use, with a
  control to move to the others; desks are chosen from a switcher (`PhoneSwitcher`). A split made
  on the iPad and opened on the iPhone keeps its panes.
- **The iPhone's window is the iPad's window shown another way** (built 2026-10-23, M5;
  `PhoneWindow.swift`): a tab bar of Hosts, Snippets and Settings, whose Connections section holds
  Keys, Known Hosts, Port Forwarding and History (design ROUND3.md §9); the terminal drawn over it,
  one pane at a time, with a strip of pane chips and a sideways swipe between them; the tab
  switcher of ROUND3.md §11. Its tabs, panes and dialogs are `WindowModel`'s and `WindowView`'s,
  so nothing about a shell differs between the two layouts, and a page is opened with
  `WindowModel.showPage`, which sets the iPad's sidebar page and the iPhone's tab together. The
  terminal is drawn over the tabs rather than presented: a dialog `WindowView` presents (a password,
  a host key) then still comes up over it.
- **The iPhone's layout is also an iPad window's of compact width** (beside another app, or in Slide
  Over), as the system's own apps do; an iPhone keeps it in landscape, where the largest are of
  regular width. The library pages take their compact form there: an inset list under the navigation
  bar's large title, search and actions, with the design's swipe actions.
- **Keyboard focus** is the platform's: each pane is a real view in a real window, so the
  `KeyboardRelay` SiliconDesk needed for its shared window is not taken; a pane that becomes the
  one in use is made first responder.
- **A pane under something drawn over it holds no keyboard** (`TerminalPaneView.covered`,
  `PagePane.covered`; Kennt on the iPhone, 2026-10-26). The iPhone's tab switcher is drawn over
  the terminal, which kept the keyboard, and the on-screen keyboard with its key row covered the
  switcher's lower half and New Tab. Covered, a terminal gives up the keyboard and refuses it
  however it comes — a tap, a focus request, or UIKit giving it back after a sheet. Uncovered, it
  takes it back only if it held it, with the on-screen keyboard shown or put away (⌨) as before. A
  page gives up its field's keyboard; the user taps the field again, as in a browser. *Why not a
  resign sent down the responder chain:* the app sent one, and it never reached the terminal. The
  view declines every action it has no menu item for (`canPerformAction`), so UIKit passed the
  resign on to a view above it.
- **A desk's menu closes it, the others, or the desks whose shells have all ended** (Close Desk,
  Close Other Desks, Close Ended Desks; with Rename Desk…, Merge Into and End Shells;
  `WindowTabStrip`). The menu is a pill's on the iPad and the Mac, and a desk held in the iPhone's
  switcher (Kennt, 2026-10-26: a swipe is not found by looking, and one would hold a tab and expect
  a menu). An ended shell is one found gone (closed
  elsewhere, expired, gone with a host's restart) or whose program exited. Such tabs pile up on a
  device that was away while another device closed the shells, and nothing brings them back.
  Shells taken over by another device or with a dropped connection are not ended.
- **A desk can be named** (Rename Desk…, Shift-Command-R; also the pill's and the ⋯ menus), as cmux
  names its tabs (Kennt, 2026-10-23); a pane's tab is renamed from its own menu (Rename Tab…, no
  key). A desk is named after its first shell (§1, above: "host · folder", a local shell by its
  folder, by its program's title only at `/`; `TabModel.automaticTitle`) until the user names it;
  the name then stays whatever runs in it, until it is cleared. **What a program
  on a host calls itself is said beside the name, not as it** (Kennt, 2026-10-24): bash's
  "kennt@kennt-Ubuntu: ~" cut to fit the iPhone's header said little and named no host, so the
  header reads "GPU Box" over "kennt@kennt-Ubuntu: ~", and Claude Code's tab "GPU Box" over "Claude
  Code · ~". **Desks named alike say what runs in each** ("GPU Box · claude"), and where that is
  the same too, their folder, and where even that is, their number from the second on ("GPU Box ·
  zsh · ~ 2") (Kennt, 2026-10-24: three "MacBook pro" tabs could not be told apart): among a
  window's desks, on the Mac as on the iPad (`WindowModel.titles`, `TabModel.titles`). This
  device's own desks alike are told apart the same way since 2026-10-27, when two shells in the home
  folder were both "kennt"; a word the title says already is not said again. The name is the
  desk's, saved with the layout (`SavedTab.name`), and stays on the device: a shell taken over on
  another device is named there by what runs in it.

## 2. Pages beside a shell

**A page a shell serves opens in a pane beside it** (Kennt, 2026-10-25, after cmux's browser pane):
what a shell on a GPU box starts — ComfyUI on 8188, JupyterLab, a dev server, TensorBoard — is seen
next to the shell that started it, in the same tab, instead of in another app. On the iPad Safari
inside the app (02-CONNECTIONS.md §5) covered the whole window, so the shell and its page could not
be seen together, and a link a shell on a host printed (`http://localhost:8188`) opened this
device's own localhost, where nothing listens.

**The pane is a browser** (Kennt, 2026-10-27): a page goes wherever its links, its redirects and the
address typed in its bar take it, and a page of the web at large can be opened beside a shell.
*Why:* developing a service from a shell on the iPad meant the page, the code and the shell side by
side, and the page left for Safari at its first link to another address — a login at Google or
GitHub that comes back to the dev server, the server deployed, its documents — so the iPad went back
and forth between apps, and a login that comes back to `localhost` broke. The Mac's browser is a
window beside; the iPad's is another app. *Turned down:* keeping the pane to its host's port, as
decided on 2026-10-25, for the reason above.

- **A page pane is a leaf of the tab's tree beside its terminals** (`PaneID.page`): it splits,
  resizes, takes the keyboard and is saved with the layout as a terminal is. It is the shell's
  companion, not a browser: a tab closes with its last shell, its pages with it, and a tab is named
  after its terminal last in use, so a page in use leaves the tab named after the shell beside it.
- **What opens one:** an `http` link to `localhost`, `127.0.0.1`, `0.0.0.0` or `[::1]`, in a pane's
  output (`LocalPage`); Open Page Beside in the menu of a port in the status line; the tab strip's
  globe, whose menu lists the ports the shell in use listens on and Web Page, a blank page of the
  web with its address field ready; and Open Location (Command-L): the address field of the page in
  use, else a page of the web beside the pane in use. A page of a host opens over a forward of its
  port (02-CONNECTIONS.md §5); a page of this Mac at the address printed. A link of the web a shell
  prints opens beside it where Settings ▸ Shell ▸ Open Web Links Beside the Shell says so — on by
  default on the iPad and iPhone, off on the Mac — else in the system's browser.
- **A page holds its forward.** It uses the forward of its host's port when one runs, else starts
  one; a forward a page started stops when the last page holding it closes, and one started
  otherwise (the Port Forwarding page, a saved forward) runs on. On the iPad and iPhone the forward
  stops with the app away and starts again when it comes back (02-CONNECTIONS.md §5); a page whose
  port here changed then loads again at the new one, at the path it showed.
- **Each host's pages keep their own website data** (cookies, storage), in a store named after the
  host (`WKWebsiteDataStore(forIdentifier:)`): every forwarded page is `127.0.0.1:<port>` here, so
  one store would hand a login to GPU box A's 8888 to whatever host's 8888 is forwarded there next.
  Pages of the web keep theirs in a store of the web's own, apart from every host's; a port page
  that goes to another site keeps that site's data with its host's, so a login that comes back to
  the server finds what it left.
- **Where a navigation goes** (`WebPage.route`): an address of the web stays in the pane, and a
  window the page opens (`target="_blank"`) opens in the same pane. A loopback address means the
  host of the shell the page is beside, as a link that shell prints does: a port page's own port
  goes to its path over its forward — a login sends the browser back to
  `http://localhost:3000/callback`, which on the iPad is the forward's port here — and another port
  of the host opens in the page's place, over a forward of its own. The page stays at one loopback
  name (`127.0.0.1` for a host's port, `localhost` for this Mac's): its own port under the other
  name is loaded again at its own, since a browser keeps cookies by name. *Evidence:* on the
  iPad the forward of 3000 got 3000 here, the login's return to `localhost:3000` counted as the
  page itself and stayed, and the dev server got no cookie on it, the one it had set at
  `127.0.0.1` (Kennt, 2026-11-02; a stand-in server logging each request's cookies). An address
  of another scheme (`mailto:`) goes to the system. Its alerts, confirmations and prompts are asked
  as the platform asks them; a file to upload is picked with the platform's picker; a download is
  saved where a file dropped on a pane goes (the Mac's Downloads, the app's Documents on the iPad
  and iPhone, `DeviceFiles.downloads`), said in the pane's bar.
- **The pane's bar** holds Back, Forward, Reload, the address field, Open in Browser and Close. The
  field shows a port page's host before the address as its shell prints it
  (`http://localhost:8188/lab`), not the forward's address here, and takes an address or words to
  search for (`WebPage.typedURL`): one with a scheme as typed, a loopback one or a name with http or
  https put before it, else a Google search. The page's title is its tooltip.
- **It is WKWebView.** 02-CONNECTIONS.md §5 kept Safari inside the app for Open in Browser because a
  web view of the app's own would have to build downloads and uploads again; Safari inside the app
  cannot be laid out in a pane (it is presented over the window), so the pane builds them, and the
  Port Forwarding page keeps Safari.
- **The iPhone shows a page as it shows a pane**: one at a time, with a chip in the pane strip;
  the sideways swipe stays the terminal's, as a page scrolls sideways itself.
- *Not done:* tabs, bookmarks, a history to search, passwords, or clearing a store's data from
  Settings.

## 3. Pages an agent uses

**A coding agent in a kept shell uses the pages beside it** (Kennt, 2026-10-25): Claude Code or
Codex on a GPU box opens the dev server it started in a page beside its shell, reads it, clicks,
types and looks, and fixes what it sees, while the user watches the same page. *Evidence:* cmux
offers this (`cmux browser`: snapshot, click, fill, eval, screenshot, and an MCP server) to agents
on the same Mac, with a relay for its `cmux ssh` workspaces whose docs name notifications but not
the browser; Wave's `wsh web open` opens a page from a host but cannot drive it; Termius has no page
at all. No terminal found lets an agent on a host, or on an iPad's host, drive the page the user
sees.

- **Agents use the pages of their host's ports only, and only while a page is at its port**
  (2026-10-27, the pane a browser). A page of the web is not among a tab's pages to an agent, and a
  port page gone to another site — a login, a link — refuses an agent's commands until it is back
  (`WebPage.isOnItsPort`). The web at large says what it likes to an agent that reads it: a far
  wider door for instructions not the user's than a server of the user's own
  (`PageAgentsTests.aPageOfTheWebIsNotAnAgents`).
- **The agent's command is the keeper program**, which is on every host whose shells are kept
  (02-CONNECTIONS.md §3) and in the Mac app: `spectashell-keeper page <command>` for any agent that
  runs commands, and `spectashell-keeper mcp`, an MCP server on standard input and output, for
  agents that take tools
  (`claude mcp add --scope user spectashell -- ~/.local/share/spectashell/current/spectashell-keeper mcp`,
  as Settings gives it, for every project of the user's). Its verbs are Playwright's and cmux's —
  open, snapshot, click, fill, type, press, select, check, wait, get, eval, screenshot, console —
  which agents already know. A host whose shells are not kept has no keeper program and no pages for
  agents: putting a program there was not what the user answered.
- **It finds its own shell.** The command looks for the keeper it runs under:
  `SPECTASHELL_KEEPER_ID`, which keepers started from 2026-11-02 set (`SDTERM_KEEPER_ID` from
  2026-10-25, read as well; 01-DESIGN.md §3.2), then its parent processes, one of which is a
  keeper's shell or the keeper itself (keepers started before set nothing). The keeper's
  description says which device holds the shell now (`meta.client_id`, `attached`); a shell no
  device holds has no page to use, and the command says so.
- **It reaches that device through a private socket on the host and the device's own SSH
  connection.** No port is opened, here or there. On a host, the core runs
  `spectashell-keeper pages-relay <device>` over an exec channel of each connection, for as long as
  the connection lasts; the relay listens at `pages/<device>.sock` in the keepers' folder, as
  private as it (0700, checked as it is, 02-CONNECTIONS.md §3), and passes each request and its
  reply through the channel. On the Mac the core listens at that path itself, for the Mac's own
  shells. *Turned down:* OpenSSH's forwarding of a Unix socket (`ssh -R` with a path): it leaves the
  socket behind when a connection drops and will not bind over it (`StreamLocalBindUnlink` is off by
  default), so the next connection's would fail, and some servers turn it off; a loopback TCP port,
  as cmux's relay uses, which any user of the host can reach and so needs a secret of its own.
- **A host drives only its own shells' pages.** The core takes a request only for a keeper of a
  terminal attached over a connection to that machine (the same connection, or one to the same
  machine id, 04-APP.md §1), and the app runs it only in the tab of that terminal. A page the agent
  opens is a page beside its shell like any other (§2): a port of its host's loopback, over a
  forward, with the host's own website data; any other address is refused. What the agent can do
  there is what the user of that host can already do — reach those ports — plus read what the page
  shows.
- **The page is the one the user sees.** Commands go to the tab's page of the port named, else the
  page the agent last used there, else the tab's only page. Every element the agent acts on is
  outlined for a moment, and the page's bar says the agent is using it. A host's agents can be kept
  off its pages from the host's menu (Let Agents Use Pages, on by default; per host, as Keep Shells
  is). That choice is the device's, kept in its settings and not synced: the page and its website
  data are the device's too.
- **What a page says is untrusted input to the agent** (2026-10-27, a review of the design). The
  agent reads the page's text — its snapshot, its console, what `eval` returns — and a page, or
  anything that put text in it (a comment, a log line, a file it lists), can tell the agent what to
  do: prompt injection. The agent's commands reach only its own host's pages, as the user of that
  host could already, so what a page can make it do on this device is limited to two things the
  app now holds back.
- **A page an agent used asks before it saves a download** (2026-10-27, `WebPage.agentUsed`). For
  as long as it is open — not only while the agent is named in its bar, since a command can set a
  download off later — every download from it asks "Save … ?" over the page; declined, nothing is
  written and its bar says so. A page no agent used saves as before (§2). *Turned down:*
  WebKit's `WKDownload.isUserInitiated`, whose answer for a script's synthetic click or a page's own
  script could not be verified.
- **The user stops agents on a page from its bar** (2026-10-27, `WebPage.agentsStopped`). While an
  agent uses the page, its bar says so with Stop; stopped, the bar says "Agents stopped" with
  Allow, and every command to that page is refused with words the agent passes on ("the user
  stopped agents on … in SpectaShell"). It holds for the page while it is open; Let Agents Use
  Pages keeps a host's agents off every page.
- **Settings ▸ Agents** gives the commands to copy that add the pages to Claude Code and Codex, on
  a host and on the Mac, and the page command for any other agent.
- **Snapshots name elements by ref.** `snapshot` gives the page as an indented tree of roles and
  names, as Playwright's accessibility snapshot does, with a ref (`e12`) on every element that can
  be acted on; a ref stays the element's until the page navigates. Actions take a ref, a CSS
  selector or a visible name. It is JavaScript in a content world of its own
  (`PageAgent.js`), so the page's scripts can neither see nor change it; `eval` runs in the page's.
  Events made by script are not the user's (`isTrusted` is false), which frameworks accept; typing
  goes through `insertText`, so a controlled input of React sees it.
- **The page's console is kept** — its last 500 lines and errors — from a script put in the page
  at its start (`PageConsole.js`), so an agent reads what the page logged and what threw.
- **On the iPad and iPhone**, as a page's forward, it works while the app is on screen
  (02-CONNECTIONS.md §5).
