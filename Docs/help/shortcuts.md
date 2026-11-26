# Keyboard shortcuts

> Author: Kennt Kim · Created: 2026-10-27 · Last updated: 2026-11-23

Every shortcut on the Mac is an item of the menu bar, so you can also find each one there, beside
the command it gives. Below are the menus in the menu bar's order, each with its items that have a
key. On the iPad, a hardware keyboard has the same keys for the commands it has (see [On the
iPad](#on-the-ipad)).

Shortcuts are written in words, with the modifiers in the order the menus show them: Control,
Option, Shift, Command, then the key.

## SpectaShell

| Shortcut | Command |
|---|---|
| Command-, | Settings… |
| Command-H | Hide SpectaShell |
| Option-Command-H | Hide Others |
| Command-Q | Quit SpectaShell |

## Shell

| Shortcut | Command |
|---|---|
| Command-N | New Window |
| Command-T | New Tab |
| Shift-Command-T | New Desk |
| Shift-Command-K | New Connection… |
| Command-D | Split Left and Right |
| Shift-Command-D | Split Top and Bottom |
| Control-Command-= | Equalize Splits |
| Shift-Command-Return | Zoom Pane |
| Command-L | Open Location… |
| Shift-Command-R | Rename Desk… |
| Command-W | Close Tab |
| Option-Command-W | Close Desk |
| Shift-Command-W | Close Window |

A window holds desks, a desk holds panes, and a pane holds tabs. New Tab opens a shell as a tab of
the pane you are working in, New Desk a new desk. Close Tab closes the tab you are working in — the
pane with it when it was its last — Close Desk the desk in front with all its panes, and Close
Window the window with all its desks. See [Working in the terminal](terminal.md).

## Edit

| Shortcut | Command |
|---|---|
| Command-Z | Undo |
| Shift-Command-Z | Redo |
| Command-X | Cut |
| Command-C | Copy |
| Command-V | Paste |
| Option-Command-V | Move Item Here |
| Shift-Command-H | Paste from History… |
| Command-A | Select All |
| Shift-Command-N | New Folder |
| Command-F | Find… |
| Command-G | Find Next |
| Shift-Command-G | Find Previous |
| Shift-Command-Up Arrow | Previous Prompt |
| Shift-Command-Down Arrow | Next Prompt |
| Shift-Command-A | Select Output |
| Command-K | Clear to Start |

Find Next goes up, to older output, and Find Previous down, to newer, since a terminal is searched
from the bottom up. **Copy Output**, at the end of the Edit menu, has no key. **Move Item Here**
and **New Folder** are SFTP's: the first moves the items you copied into the folder you are in,
rather than copying them, as the Finder's does (see [In SFTP](#in-sftp)).

## Snippets

The Snippets menu lists the snippets for the host of the pane you are working in, so its items
change as you move between panes. The first nine take Control-Option-1 to 9, in the order the menu
shows them (see [Other keys](#other-keys)). **Edit Snippets…** at its end has no key.

## View

| Shortcut | Command |
|---|---|
| Command-+ | Bigger Text |
| Command-− | Smaller Text |
| Command-0 | Actual Size |
| Option-Command-I | Show Side Panel |
| Shift-Command-U | Go to Next Waiting |

**Show Status Line**, in the same menu, has no key.

## Window

| Shortcut | Command |
|---|---|
| Command-M | Minimize |
| Shift-Command-[ | Select Previous Desk |
| Shift-Command-] | Select Next Desk |
| Control-Shift-Tab | Select Previous Tab |
| Control-Tab | Select Next Tab |

Command-1 to Command-9 show the desk of that number. Select Previous Tab and Select Next Tab go
round the tabs of the pane you are working in.

## Help

| Shortcut | Command |
|---|---|
| Command-? | SpectaShell Help |

## Other keys

These keys are not menu items.

| Keys | What they do |
|---|---|
| Control-Option-1 to 9 | Run one of the first nine snippets of the Snippets menu in the pane you are working in |
| Command-click | Open a link, or a file that a printed path names |
| Option-Left Arrow, Option-Right Arrow | Move the cursor by a word |
| Page Up, Page Down | Scroll the history; in a full-screen program, they go to the program |
| Shift-Page Up, Shift-Page Down | Always go to the program |
| Shift-drag | Select text while a program uses the mouse |
| Return, Shift-Return | In the find bar: go to the older match, or the newer one |
| Escape | In the find bar: close it, and type in the terminal again |

## In SFTP

While a pane of the SFTP page has the keyboard (click in its list first):

| Keys | What they do |
|---|---|
| Tab, Shift-Tab | Go to the other pane, when two are shown |
| Shift-Command-Right Arrow, Shift-Command-Left Arrow | Copy the selection to the other pane, the one the arrow points to |
| Option-Shift-Command-Right Arrow, Option-Shift-Command-Left Arrow | Move the selection to the other pane, when both show the same place |
| Shift-Command-N | New Folder |
| Option-Command-V | Move Item Here: move the items you copied into this folder |
| Command-Delete | Move to Trash |
| Return, Command-Down Arrow | Open |
| Space | Quick Look |

**For Norton Commander users**, its keys work too: **F5** copies to the other pane, **F6** moves
there, **F7** makes a folder and **F8** moves to the Trash (rather than deleting, so Undo brings
items back). On a Mac keyboard, hold **fn** with them, unless the keys are set to work as standard
function keys in System Settings › Keyboard. The iPad's Magic Keyboard has no function keys; the
other keys above work there.

Between two places — this device and a host, or two hosts — items are only copied: the originals
stay. Move, and its keys, works between two panes on the same place.

## On the iPad

With a hardware keyboard, hold Command to see the shortcuts the system lists for SpectaShell. The
keys are the Mac's:

- **SpectaShell**: **Settings…** (Command-,).
- **File**: **New Tab** (Command-T), **New Desk** (Shift-Command-T) and **New Connection…**
  (Shift-Command-K).
- **Shell**: **Split Left and Right** (Command-D), **Split Top and Bottom** (Shift-Command-D),
  **Equalize Splits** (Control-Command-=), **Zoom Pane** (Shift-Command-Return), **Open
  Location…** (Command-L), **Rename Desk…** (Shift-Command-R), **Close Tab** (Command-W), **Close
  Desk** (Option-Command-W), **Select Previous Desk** (Shift-Command-[), **Select Next Desk**
  (Shift-Command-]), **Select Previous Tab** (Control-Shift-Tab), **Select Next Tab**
  (Control-Tab), and the desks by number, Command-1 to Command-9.
- **Edit**: after the system's **Copy** (Command-C), **Paste** (Command-V) and **Select All**
  (Command-A), **Paste from History…** (Shift-Command-H), **Find…** (Command-F), **Find Next**
  (Command-G), **Find Previous** (Shift-Command-G), **Previous Prompt** (Shift-Command-Up Arrow),
  **Next Prompt** (Shift-Command-Down Arrow), **Select Output** (Shift-Command-A) and **Copy
  Output**, **Clear to Start** (Command-K). They act on the terminal you are typing in.
- **View**: **Bigger Text** (Command-+), **Smaller Text** (Command-−), **Actual Size**
  (Command-0), **Show Status Line**, **Show Side Panel** (Option-Command-I), which shows on an iPad
  in landscape, and **Go to Next Waiting** (Shift-Command-U).
- **Snippets**: the first nine snippets for the host of the pane you are working in, with
  Control-Option-1 to 9, and **Edit Snippets…**.
- **Help**: **SpectaShell Help** (Command-?).

The other keys in [Other keys](#other-keys) work too, with Command-tap for Command-click. An iPhone
with a keyboard has the same keys.
