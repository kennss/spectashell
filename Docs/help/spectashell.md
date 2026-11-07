# Using SpectaShell

> Author: Kennt Kim · Created: 2026-10-27 · Last updated: 2026-11-07

SpectaShell is a terminal for the Mac, the iPad and the iPhone. On a Mac it opens shells on the Mac
itself. On every device it opens shells on any machine you can log in to over SSH — a server, a
NAS, a router, a GPU box, another Mac — with nothing to install there first.

Where a host allows it, SpectaShell can keep your shells running there: a small program,
`spectashell-keeper`, holds each shell and its last output, so a shell goes on when the connection
drops, the iPad sleeps or SpectaShell quits, and comes back with its screen when you open it again,
from this device or another one (see [Shells that keep running](keepers.md)). A host without one
still works, over plain SSH.

Your hosts, groups, snippets, triggers, trusted host keys, the terminal's fonts and themes, and
your notification rules sync to your other devices through your own iCloud. This device's key and
your passwords never leave it (see [Your devices, keys and iCloud](devices.md)).

## The window

A window has a sidebar on its left, a strip of tabs along its top, and under the strip the page or
the terminal tab you chose. On the Mac, the tab strip is in the window's title bar, beside the
window's buttons. The iPhone lays the same things out another way (see [On the
iPhone](#on-the-iphone)).

When the Mac app opens, the windows you had last time come back with their shells, and the window
in front shows Hosts.

## The sidebar

The sidebar lists the pages of SpectaShell. Click a row to show its page in the window; a number
beside a row says how many there are, such as how many hosts you keep.

Under **Connections**:

- **Hosts**: your hosts and groups. Click a host to connect to it (see [Hosts and
  connections](hosts.md)).
- **Running**, set in under Hosts: the shells kept running on your Mac and on your hosts,
  whichever of your devices started them. It is a section of the Hosts page. The dot beside it is
  grey when no shell is running, green when some are, amber while one waits for you, and red while
  one needs you (see [Shells that keep running](keepers.md)).
- **SFTP**: the file manager, for the files on a host and on this device.
- **Port Forwarding**: ports of a host reached from this device. The number beside it is the
  forwards running now. Both are in [Files, ports and pages](files.md).

Under **Library**:

- **Snippets**: commands you save, to run in a shell.
- **Keys**: this device's key, the hosts it is on, and your other devices.
- **Known Hosts**: the host keys SpectaShell trusts.
- **History**: the commands run in the shells on this device, to run again or copy.

At the foot of the sidebar are **Help**, which opens this help, and this device's row: its name,
and under it how iCloud stands — "Synced" and how long ago, "Syncing…", "Sync is off", "Not signed
in", or what went wrong. While SpectaShell waits to read iCloud before it puts a key on any host,
the row also says "Keys wait for iCloud". Click the row to open Settings.

The button at the top right of the sidebar, **Hide Sidebar**, closes it; **Show Sidebar**, first in
the tab strip, opens it again. On an iPad in portrait, the sidebar opens over the page rather than
beside it. On the iPad, the gear at the top of the sidebar opens Settings too.

## The strip of desks

From left to right:

- **The page.** The first pill names the page you chose in the sidebar — Hosts, Snippets, Port
  Forwarding — and is always there. Click it to go back to that page from a terminal.
- **Desks.** Each desk — a place to work on one thing, holding panes, each pane holding tabs (see
  [Working in the terminal](terminal.md#desks-panes-and-tabs)) — shows its host's tile, its name
  and its marks, such as one that waits for you. Click a desk to show it. Its menu (a right click,
  or touch and hold on the iPad) has **Rename Desk…**, **Merge Into**, **Close Desk**, **End
  Shells** for shells another device started, **Close Other Desks**, and **Close Ended Desks** when
  shells have ended on other desks. On the Mac, the desk in front, and
  any desk under the pointer, has a close button.
- The + button, **New Desk**, opens a new desk with a shell on the host of the pane you are working
  in. On the Mac, with no host there, it opens a shell on the Mac, in the folder of the pane you
  are working in, or in your home folder from a page. On the iPad, with no host, it shows Hosts, to
  choose one.

While a desk is in front, the strip's right end has more:

- The ⋯ button, **More**: the menu of the pane you are working in.
- **Show Side Panel**, the right-hand panel beside the terminal, where it fits.

Each pane of a desk has a thin bar of its own above it: its tabs, then **New Tab** (+), the globe
(**Open a Page as a Tab**: one of the ports its shell is listening on, under "Ports of This Shell",
or **Web Page**; see [Files, ports and pages](files.md)), and the two split buttons, **Split Left
and Right** and **Split Top and Bottom**, which put a new pane beside that pane, or under it.

The bell, on every page and tab, holds the notifications: a shell waiting for you, a long command
that finished, a trigger's match, a connection that ended or could not be made, and what your hosts
sent while you were away. Its number is how many you have not seen; a notification opens its pane.
See [Working in the terminal](terminal.md) for tabs, panes and what is in them.

## On the iPhone

The iPhone has a tab bar at the bottom instead of the sidebar:

- **Hosts**, with Running as its first section. Its badge counts the shells waiting for you.
- **SFTP**, the file manager.
- **Snippets**.
- **Settings**, which also holds, under Connections, **Keys**, **Known Hosts**,
  **Port Forwarding**, **History** and **Help**.

A terminal opens over the tab bar, one pane at a time; the number at its top right opens the
switcher, with all your desks and **New Desk**. An iPad window beside another app, or in Slide Over,
takes the iPhone's layout too. See [On the iPad and iPhone](ipad-iphone.md).

## The Mac's menu bar

- **SpectaShell**: **About SpectaShell**, **Settings…** (Command-,), and
  **Quit SpectaShell** (Command-Q).
- **Shell**: new windows, desks, tabs and connections, splits, and closing them.
  **New Window** (Command-N) opens a window with a shell on the Mac, **New Desk**
  (Shift-Command-T) does what the + button does, **New Tab** (Command-T) opens a shell as a tab of
  the pane you are working in, and **New Connection…** (Shift-Command-K) shows Hosts.
- **Edit**: copy and paste, finding text, and moving between the prompts and output of commands.
- **Snippets**: the snippets for the host of the pane you are working in.
- **View**: text size, the status line and the side panel, and
  **Go to Next Waiting** (Shift-Command-U).
- **Window**: moving between tabs, and the system's window commands.
- **Help**: **SpectaShell Help** (Command-?).

Every shortcut is listed in [Keyboard shortcuts](shortcuts.md). An iPad with a keyboard has the
Shell menu's commands and Help, with the same keys (see [On the iPad and iPhone](ipad-iphone.md)).

## Settings

On the Mac, Settings is a window of its own with a tab for each part; on the iPad it opens over the
window; on the iPhone it is the Settings tab.

- **Text**: the terminal's font and size, ligatures, line spacing and the Chinese font, with a
  preview, and fonts you add (see [Working in the terminal](terminal.md)).
- **Colours**: light or dark (**Appearance**), the terminal's theme — or one for light and one for
  dark — Minimum Contrast, themes you import, and on the Mac the sidebar's size.
- **Keyboard**: **Use Option as Meta**, and on the iPad and iPhone the key row above the on-screen
  keyboard.
- **Shell**: the bell, the scroll bar, **Shell Integration**, **Open Web Links Beside the Shell**,
  **Search With** (the engine a page's address field searches, Google at first) and, on the Mac,
  **Ask Before Quitting** (on at first: ⌘Q asks before SpectaShell quits; your shells keep running
  in their keepers either way).
- **Notifications**: **Notify This Device**, and what notifies you on all your devices — **Needs
  You**, **Finished**, **From Programs**, **A Command Ends** — with **While I'm Using SpectaShell**
  and **The Mac Is Away** (see [When a program wants you](terminal.md#when-a-program-wants-you)).
- **Triggers**: patterns in what shells print, highlighted or notified.
- **Agents**: how a coding agent in a kept shell can use the pages beside it.
- **This Device**: the name your other devices call this one, and syncing through iCloud, with
  **Sync Now**.
- **About**: SpectaShell's version, and the licences of the fonts, themes and libraries it
  includes.

## Getting help

This help opens from:

- **Help**, at the foot of the sidebar, on the Mac and the iPad.
- **Help ▸ SpectaShell Help** (Command-?) on the Mac. On an iPad with a keyboard, the same key
  opens it.
- **Settings ▸ Help** on the iPhone.

The list of documents has a search field: it keeps the documents that hold every word you type.
Links lead to other documents and to their sections, and Back and Forward go through the ones you
read.

## Where to go next

- [Hosts and connections](hosts.md): adding hosts, connecting, and what a first connection asks.
- [Shells that keep running](keepers.md): keepers, Running, taking a shell over from another
  device, and watching one.
- [Working in the terminal](terminal.md): tabs, panes, selecting, finding, links, snippets,
  triggers and history.
- [Files, ports and pages](files.md): the file manager, port forwarding, and pages beside a shell.
- [Your devices, keys and iCloud](devices.md): the device key, your other devices, and what syncs.
- [Teams](teams.md): sharing a group of hosts with other people.
- [On the iPad and iPhone](ipad-iphone.md): touch, the key row, and the iPhone's layout.
- [Keyboard shortcuts](shortcuts.md), [Security and privacy](security.md), [What SpectaShell does
  not do](limits.md) and [When something goes wrong](troubleshooting.md).
