# What SpectaShell does not do

> Author: Kennt Kim · Created: 2026-10-27 · Last updated: 2026-10-27

Some things other terminals do, SpectaShell leaves out on purpose, and a few are still to come.
Each is here with the reason, so you know what to use instead.

## No notifications while the app is closed

**SpectaShell tells you about a waiting agent or a finished command only while it runs.** Reaching
an app that is not running needs a push server, and SpectaShell runs no server of its own. An iPad
or iPhone stops SpectaShell soon after it leaves the screen, so its notifications stop then too.

The shell itself is not affected: in a keeper it goes on running on its host, and when you open
SpectaShell again its pane comes back with its screen, marked if it still waits for you. See [On
the iPad and iPhone](ipad-iphone.md#in-the-background).

## No mosh

**SpectaShell reaches hosts over SSH, without mosh.** Keepers already keep a shell across a lost
connection, a sleeping device and a quit app, which is what mosh is used for, and mosh would need
its own server installed on every host. See [Shells that keep running](keepers.md).

## Telnet: planned

**Telnet is not available yet; it is planned**, for console servers, network labs and devices that
have no SSH server.

## Serial ports: planned

**Serial ports are not available yet; they are planned as a serial port of a Mac or Linux host,
held by its keeper.** A board's console then stays open with the app closed, and your other devices
open it or watch it there, as they do a kept shell.

A USB serial adapter plugged straight into an iPad comes later: it needs a driver Apple approves,
and an iPad with an M-series chip.

Until then, open the port in a shell on the machine the cable is plugged into, for example:

```sh
screen /dev/cu.usbserial-… 115200
```

## Apple devices only

**SpectaShell runs on the Mac, the iPad and the iPhone only** (macOS 15, iPadOS 18 and iOS 18 or
later). It is made of each platform's own controls, and keeps each device's key in its Secure
Enclave where the device has one, so there is no version for Windows, Linux or Android. Any machine
you can reach over SSH can be a host.

## No local shell on the iPad or iPhone

**On an iPad or iPhone, every shell is on another machine.** iPadOS and iOS run no shell of their
own. Your Mac can be one of the hosts the iPad and iPhone reach (see [No local
shell](ipad-iphone.md#no-local-shell)).

## No pictures in the terminal

**Pictures that programs draw in a terminal are not shown** — `imgcat`, the kitty graphics
protocol, sixel. The terminal shows text. To look at an image on a host, open it in SFTP, where
it shows in Quick Look (see [Files, ports and pages](files.md)).

## No password vault

**SpectaShell never stores a password or a passphrase, so there is none to sync.** A connection
asks for one each time it needs it. To log in without typing one, let a host take this device's
key: SpectaShell offers to add it after you log in with a password (see [Your devices, keys and
iCloud](devices.md)). Each device has a key of its own, which never leaves it.

The one kind of secret SpectaShell keeps is a cloud account's credentials, for listing its
machines. They are kept in the Keychain, and reach your other devices through iCloud Keychain
when you leave that on, not with the rest of what syncs.

## Port forwarding in one direction

**A forward opens a port of a host on this device, and on this device only.** It listens on
127.0.0.1, never on your network, since SpectaShell runs no network service of its own, and it
reaches the port on the host itself (`localhost` there). Forwards from the host back to your device
(`ssh -R`) and SOCKS proxies (`ssh -D`) are not offered. See [Files, ports and pages](files.md).
