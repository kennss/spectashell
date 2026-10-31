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
- `host/` — the demo home: `zshrc` (the prompt) and `demo/`, three projects (`aurora`, a web page;
  `ledger-api`; `vit-train`, a training run that prints its loss). The projects are what the videos
  show on screen, so they carry no header comments; each becomes a Git repository of a demo author.
- `shoot.sh` — makes a simulator for each kind (`ipad`, `iphone`), builds and installs the app, sets
  up the demo host in it, and records a scene in two parts. Its test gets the scene ready against
  the app the script launched — a shell open, a command running — and ends; then its take, in
  `take()`, is recorded with `simctl io recordVideo` while the script plays what happens (the
  network gone for a few seconds) and waits. The video and a poster go to `.build/site-media/out/`.
- `client/sdTermUITests/SiteScenes.swift` — the scenes' tests, `testScene<Name>`. Each plays the
  app as a person would, activating the running app rather than launching it, so the app outlives
  the test. It saves the screen's elements at each step (`hierarchy-*.txt`, `screen-*.png` in
  `.build/site-media/scenes/<scene>/`) for whoever changes it.

## Recording

```sh
scripts/site-media/shoot.sh prepare ipad        # once: the simulator, the app, the demo host
scripts/site-media/shoot.sh setup ipad          # once: the demo host in the app's host book (iphone too)
scripts/site-media/shoot.sh scene ipad Sessions # .build/site-media/out/sessions-ipad.mp4 and .jpg
scripts/site-media/studio.sh down               # after: the demo host and its keepers stopped
```

| Scene | Kind | What it shows |
|---|---|---|
| `Sessions` | iPad | A training run on the host; the network gone for 5 seconds; the pane back with the run still going |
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

## Rules

- **Demo data only.** Nothing of a real machine, address, account or key appears: the host is
  `sam@studio` at 127.0.0.1, the projects are `host/demo`, the simulators are named as the devices
  they stand for. iCloud sync is off in the app on each simulator, so no demo record reaches an
  account.
- **The demo host takes keys only.** `sitehost` runs what it is asked as this Mac's user, with no
  sandbox, so it takes no password: only the keys `studio.sh authorize` put in the demo home's
  `.ssh/authorized_keys`, the recording simulators' device keys, read from the host book the app
  keeps there. It listens on loopback only, which a simulator shares. Stop it when the recording is
  done.
- **A scene waits on the app's own marks** — a pane's size label, a dialog's buttons — never on what
  a shell printed, which the terminal does not show to accessibility.
