# Site media — the website's recordings, made again with one command

> Author: Kennt Kim · Created: 2026-11-01 · Last updated: 2026-11-01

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
- `compose.py` — every video's last step: each recording in a drawn device (an iPad Pro in
  landscape, an iPhone Pro upright, with their shadows) at the two screens' true sizes to each other,
  on the site's background, 1920 × 1080. Together the iPhone stands in front of the iPad. The devices
  are drawn there, not Apple's product images, whose use has terms of its own.
- `macdemo.py`, `window.swift` — the Mac: the app run in its demo mode (`SPECTASHELL_DEMO`,
  client/sdTerm/Shared/DemoMode.swift; 04-APP.md §7) on the iPad's demo world, its window opening on
  a shell kept on the demo host; and that window found on screen, to record it alone with
  `screencapture`. The user's own app, files, settings and keys are never touched.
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
| `stills` | iPad | Hosts, SFTP, Port Forwarding, Snippets, Keys and History with seed.py's data, turned and cropped to the page as the site's pictures are |
| `PageTour` | iPad | aurora's page opened beside its shell and driven by `spectashell-keeper page`. Does not work yet: the page never loads and a page of port 0 opens (Docs/TODO-2026-10-27.md) |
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

## Rules

- **Demo data only.** Nothing of a real machine, address, account or key appears: the host is
  `sam@studio` at 127.0.0.1, the projects are `host/demo`, the simulators are named as the devices
  they stand for. iCloud sync is off in the app on each simulator, so no demo record reaches an
  account.
- **The demo host forwards only to itself.** A page beside a shell is a port of the shell's
  machine, so `sitehost` carries forwards (`direct-tcpip`) to its own loopback and refuses the rest.
- **The demo host takes keys only.** `sitehost` runs what it is asked as this Mac's user, with no
  sandbox, so it takes no password: only the keys `studio.sh authorize` put in the demo home's
  `.ssh/authorized_keys`, the recording simulators' device keys, read from the host book the app
  keeps there. It listens on loopback only, which a simulator shares. Stop it when the recording is
  done.
- **A scene waits on the app's own marks** — a pane's size label, a dialog's buttons — never on what
  a shell printed, which the terminal does not show to accessibility.
