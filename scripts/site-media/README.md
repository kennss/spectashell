# Site media — the website's recordings, made again with one command

> Author: Kennt Kim · Created: 2026-11-01 · Last updated: 2026-12-13

The website shows the app at work in short videos, one for each thing it claims (Kennt, 2026-11-01:
"at the level of getmoshi.app, which shows the product moving, not screenshots"). They are recorded
here, in simulators, from scenes written as UI tests. When the app's look changes — its accent did
on 2026-11-01, and every video of the site was then out of date — recording them again is a command
per scene, not an evening at two devices.

## What is in it

- `studio.sh` — the demo host: `core/cmd/sitehost`, the core's test SSH server, on this Mac's
  loopback (127.0.0.1:2222) as `sam@studio`, its home `/Users/Shared/sam` made from `host/`. What a
  recording shows is the demo's: no user name, path or file of this Mac's.
- `host/` — the demo home: `zshrc` (the prompt) and `demo/`, three projects (`aurora`, a web page,
  and `tour.sh`, which drives it beside its shell as an agent does; `ledger-api`, and `deploy.sh`,
  which asks before production; `vit-train`, a training run's live dashboard — progress, a braille
  loss chart, GPU meters, its events — laid out for an iPad or a phone). The projects are
  what the videos show on screen, so they carry no header comments; each becomes a Git repository of
  a demo author. A script that must act while a take is rolling waits for the take's cue, a file
  `.cue` in the demo home that `shoot.sh` makes.
- `shoot.sh` — makes a simulator for each kind (`ipad`, `iphone`), builds and installs the app, sets
  up the demo host in it, and records a scene in two parts. Its test gets the scene ready against
  the app the script launched — a shell open, a command running — and ends; then its take, in
  `take()`, is recorded with `simctl io recordVideo` while the script plays what happens (the
  network gone for a few seconds) and waits. The video and a poster go to `.build/site-media/out/`.
- `compose.py` — every video's last step: each recording in a drawn device (a MacBook Pro, an iPad
  Pro in landscape, an iPhone Pro upright, with their shadows) at the screens' true sizes to each
  other, on the site's background, 1920 × 1080. Together the iPhone stands in front of the iPad; all
  three, the MacBook large in the middle with the iPad and the iPhone in front of it. `--zoom` pushes
  in on a device's screen, or a part of it (a banner, a switch), from a given second. The devices
  are drawn there, not Apple's product images, whose use has terms of its own.
- `lockscreen.py` — an iPhone's lock screen receiving SpectaShell's notifications, drawn, for the
  Notifications scenes the simulator cannot record (it takes no wallpaper and gets no push): the
  amber wallpaper, the time, and each notification in the app's own words (PushContent). `--focus`
  shows the newest held, as iOS shows it; `--stack-out` writes where the stack ended, for
  compose.py's `--zoom`.
- `macdemo.py`, `window.swift` — the Mac: the app run in its demo mode (`SPECTASHELL_DEMO`,
  client/sdTerm/Shared/DemoMode.swift; 04-APP.md §7) on the iPad's demo world, its window opening on
  a shell kept on the demo host; and that window found on screen, to record it alone with
  `screencapture`. The user's own app, files, settings and keys are never touched.
- `still.py` — the Overview's desk picture: the Mac's window taken alone, large, with the iPad's and
  the iPhone's screens in compose.py's devices before its lower right, on the page's own background.
  `macdemo.py desk` starts the desk's shells and lays out its window: Claude Code and Codex, the
  user's own and signed in, on this Mac in `~/demo` (the demo host's HOME has no login keychain),
  beside a training run on the demo host.
- `seed.py` — the demo data the SSH Client's pictures show, put in a simulator's app while it is
  stopped: hosts in two groups (addresses of 192.0.2.0/24, kept for documentation), saved forwards,
  snippets, a trigger, a few files of the device's, and its history emptied. Every scene's app is
  launched with it (`launch_app`), so all start from the same world.
- `client/sdTermUITests/SiteScenes.swift` — the scenes' tests, `testScene<Name>`. Each plays the
  app as a person would, activating the running app rather than launching it, so the app outlives
  the test. It saves the screen's elements at each step (`hierarchy-*.txt`, `screen-*.png` in
  `.build/site-media/scenes/<scene>/`) for whoever changes it.

## Recording

```sh
scripts/site-media/shoot.sh prepare ipad        # once: the simulator, the app, the demo host
scripts/site-media/shoot.sh setup ipad          # once: the demo host in the app's host book (iphone too)
scripts/site-media/shoot.sh scene ipad Sessions # .build/site-media/out/sessions-ipad.mp4 and .jpg
scripts/site-media/shoot.sh pair Watch          # both simulators: out/watch.mp4 (also SameShell, NoWindow)
scripts/site-media/shoot.sh stills              # the SSH Client's pictures: out/stills/feat-*.jpg
scripts/site-media/shoot.sh firstlaunch         # out/first-launch.mp4
scripts/site-media/shoot.sh mac SameShell       # the Mac, then all three: out/mac-same-shell.mp4
scripts/site-media/shoot.sh files               # SFTP's drag, from the scene's frames: out/files.mp4
scripts/site-media/shoot.sh scrollback          # out/scrollback.mp4
scripts/site-media/shoot.sh switch              # out/notify-switch.mp4
scripts/site-media/shoot.sh desk                # out/desk.jpg (Screen Recording; desk-compose <png> by hand)
scripts/site-media/studio.sh down               # after: the demo host and its keepers stopped
```

| Scene | Kind | What it shows |
|---|---|---|
| `Sessions` | iPad | A training run on the host; the network gone for 5 seconds; the pane back with the run still going |
| `pair Watch` | both | The iPhone watches the iPad's shell: the training in both, "Watching · iPad Pro has the keyboard" |
| `pair SameShell` | both | The training on the iPad; then the iPhone opens it, and the iPad says another device took it |
| `pair NoWindow` | both | The iPad's app quit with a deploy running; the deploy asks, and the iPhone's Running card turns amber. Running is listed every 30 seconds (RunningShells.refreshEvery), so the take is cut to the moment it turns (`amber_at`) |
| `TriggerNaN` | iPad | The run's log beside its dashboard (`train.py --log`); on the cue the loss goes to nan: the trigger "Loss is NaN" (seed.py) lights the line, marks the log's pane and notifies, the pane not being the one looked at |
| `firstlaunch` | iPhone | The app's first launch on a simulator made for it and removed after: a second of the Home Screen, then Hosts from the app's first frame (`drawn_at`; a Debug build's cold start is seconds of black) |
| `mac SameShell` | all three | The dashboard on the iPad, then on the Mac, which opens that shell at launch; the iPhone takes it from the Mac, and the Mac and the iPad say another device took it. The Mac shows Hosts at launch (MacWindows.restore), so the shell's tab is brought in front with Select Next Tab, sent by System Events |
| `files` | iPad | SFTP's two panes, this iPad's files and the demo host's, and a file dragged from one to the other |
| `scrollback` | iPad | The run's log in a kept shell; the app left for the Home Screen and back, the screen as it was; then scrolled back through what it printed |
| `switch` | iPhone | Settings, closing in on Notify This Device as it turns on. The simulator gets no push token and shows "Waiting for Apple…" under the switch, so the frames after the tap are the frame before it with the switch's own pixels from after it |
| `desk` | all three | The Overview's picture: the Mac's window, Claude Code asking before an edit, Codex's review, the run's log on the demo host and the page; before it the iPad on the run's dashboard and the iPhone on a deploy asking before production. Claude Code is given 90 seconds to reach its question, where its default permission mode holds it |
| `stills` | iPad | Hosts, SFTP, Port Forwarding, Snippets, Keys and History with seed.py's data, turned and cropped to the page as the site's pictures are |
| `PageTour` | iPad | aurora's page opened beside its shell and driven by `spectashell-keeper page`. Its first takes found the page never loading and a page of port 0 opening: the forward's state and its port reached the page as two changes, so the page loaded port 0 between them (fixed on 2026-11-02, `ForwardUpdateTests`; not recorded again since) |
| `Notifications` | iPhone | A command's own notification (OSC 777) arriving on the Home Screen through the relay, no app open. Not recorded yet: the simulator's app gets no APNs token (Settings says "Waiting for Apple…"; its apsd reaches the sandbox and holds the app's iCloud topic, never the app's own), 2026-11-01 |

## Why a scene is recorded after its test

`simctl io recordVideo` gets no frames while a UI test holds the simulator (2026-11-01). A take
recorded during its test had 49 frames in its first 1.4 seconds and none in the 18 after, while the
screen changed throughout; it made no difference whether the test was idle (`Thread.sleep`),
tapped, or ran with Xcode's own screen capture off. Recorded with no test attached, the same
screens gave a frame at every change. So the test only gets the scene ready, and the script records
what follows. The recorder writes a frame only when the screen changes; the encoding makes a steady
30 a second.

The terminal is recorded at 22 points on the iPad and 17 on the iPhone (`shoot.sh`'s `font_size`):
at the app's own 14, its text could not be read in a video a third of a web page wide.

Two devices are recorded at once after both tests end, and put together in one frame (compose.py).
The recorder writes a frame only when a screen changes, so a screen that stood still ends its file
early: each recorder's seconds are noted beside its file (`<file>.seconds`), and the recording is
held on its last frame to them.

The simulator cannot be given a wallpaper: its wallpaper editor never draws the photo, and saves
black (2026-11-01).

`files`, `scrollback` and `switch` are made from screenshots, not the recorder: the test takes its
own (`XCUIScreen`, named by milliseconds since its start, `frames.start`), which works while it
holds the simulator, as the recorder does not. While `files` drags, the test can take none, so two
`simctl io screenshot` loops beside it take them by the clock, and the script ends them however it
ends. `frames_video` shows each screenshot until the next one's time.

## Rules

- **Demo data only.** Nothing of a real machine, address, account or key appears: the host is
  `sam@studio` at 127.0.0.1, the projects are `host/demo`, the simulators are named as the devices
  they stand for. iCloud sync is off in the app on each simulator, so no demo record reaches an
  account.
- **The Mac's demo is the Developer ID build, off the Desktop and out of the script's shell.** It
  is the Release build signed as the installed app is (`release-mac.sh`, not notarized, into
  `~/Library/Caches/ai.calidalab.sdterm.site-media`, its folder beside it). macOS keeps one privacy
  grant a bundle id, checked against the signature it was given to: a Debug build, of the app's
  bundle id but another signature, asking for the Desktop or Screen Recording replaced the
  installed app's grant, and its shells lost the Desktop (2026-11-20). It is launched with a
  login's environment only (`mac_open`): `open` passes on its own, and the demo had the keeper id
  of the shell that ran the script.
- **The demo host forwards only to itself.** A page beside a shell is a port of the shell's
  machine, so `sitehost` carries forwards (`direct-tcpip`) to its own loopback and refuses the rest.
- **The demo host takes keys only.** `sitehost` runs what it is asked as this Mac's user, with no
  sandbox, so it takes no password: only the keys `studio.sh authorize` put in the demo home's
  `.ssh/authorized_keys`, the recording simulators' device keys, read from the host book the app
  keeps there. It listens on loopback only, which a simulator shares. Stop it when the recording is
  done.
- **The demo host's files are fenced.** Its SFTP (`core/cmd/sitehost/jail.go`) serves the demo
  home as itself and every other path from a root of the demo's own, made at start
  (`Users/Shared/sam`, `Volumes/Archive`): served as they were, the app's Files listed this Mac's own
  disks from `/Volumes` (2026-11-01). Paths are cleaned first, so `..` cannot climb out, and links
  are neither made nor read.
- **A scene waits on the app's own marks** — a pane's size label, a dialog's buttons — never on what
  a shell printed, which the terminal does not show to accessibility.
