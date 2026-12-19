# Per-app shortcuts for a USB triple foot pedal on macOS

Give each of the three pedals a different keyboard shortcut in each Mac app, and on each website in Orion, Safari and Chrome. In Zoom the middle pedal can mute you with ⇧⌘A; on `teams.microsoft.com` the same pedal can send ⇧⌘M.

There are two parts:

1. **The pedal's own memory** is rewritten once, so the pedals send F16, F17 and F19 instead of their original keys.
2. **Pedals**, a small menu-bar app, listens for those three keys and types the shortcut you've set for the app in front. It sees no other keys, and it installs no driver.

## Which pedal

| | |
|---|---|
| Model | ECS-UPROGRAM-FP, three pedals (VEC Infinity-3 shell), sold by Executive Communication Systems |
| USB ID | vendor `413d`, product `2107` (16701 / 8455 in decimal) |
| Controller | PCsensor type |

To check yours, plug it in and run:

```bash
ioreg -p IOUSB -l -w0 | grep -E '"idVendor" = 16701|"idProduct" = 8455'
```

Other pedals with this ID should take the same commands, though their pedals may be wired in a different order. [footswitch](https://github.com/rgerganov/footswitch) lists more IDs it can program; I haven't tried them.

## Tested on

- macOS 27.2.1, M1 MacBook Pro
- ECS-UPROGRAM-FP, `413d:2107`

`build.sh` targets Apple silicon and macOS 14 or later.

## Install

You need Xcode's command-line tools (`xcode-select --install`). Run everything from this folder.

**1. Build the pedal programmer.** This downloads footswitch and hidapi from their own repositories and compiles them.

```bash
./build-footswitch.sh
```

**2. Back up what the pedal sends now.** Do this before you write anything: the pedal keeps no copy.

```bash
./footswitch -r | tee pedal-backup.txt
```

**3. Write the new keys.** Every write replaces all three pedals, and any pedal you leave out is cleared.

```bash
./footswitch -1 -k f16 -2 -k f19 -3 -k f17
```

On my pedal, switch 1 is the left pedal, 2 is the right and 3 is the middle. `./footswitch -r` should now show `f16`, `f19`, `f17`.

**4. Build and install the app.** The first script makes a local signing certificate, so macOS keeps the app's permissions when you rebuild it. The second puts `Pedals.app` in `~/Applications`.

```bash
./setup-signing.sh
```

```bash
./build.sh
```

**5. Open Pedals** and allow it under System Settings → Privacy & Security → Accessibility, which it needs to type shortcuts. The first time you press a pedal in a browser with a website row set, macOS also asks whether Pedals may control that browser. It uses this to read the front tab's address.

Press each pedal with the settings window open, and its column header flashes. If the wrong header flashes, swap the keys in step 3.

## Use

Click a cell and press the shortcut you want. A website row comes first, then the app's row, then "All other apps". A blank cell falls through to the next one.

Settings are saved in `~/Library/Application Support/Pedals/config.json`.

If a pedal misbehaves, switch on "Log presses" in the settings. Each press is then written to `~/Library/Logs/Pedals.log` with the app in front and, if you've set any website rows, the site. The log is off by default and stays on your Mac.

## Undo

**Restore the pedal.** Turn each line of `pedal-backup.txt` back into options, and write all three pedals in one command:

| The backup shows | Write |
|---|---|
| `tab` | `-k tab` |
| `l_alt+]` | `-m l_alt -k ]` |
| `l_ctrl+l_shift+s` | `-m l_ctrl -m l_shift -k s` |
| `hello<enter>` (text) | `-s hello -a enter` |
| `mouse_left X=0 Y=0 W=0` | `-b mouse_left` |
| `unconfigured` | leave that pedal out |

Mine read `l_alt+]`, `XF86AudioPause` and `tab` before I changed it, so this puts it back:

```bash
./footswitch -1 -m l_alt -k ] -2 -k XF86AudioPause -3 -k tab
```

Run `./footswitch -r` again and compare it with your backup.

**Remove the app.** Turn off "Launch at login" in its settings and quit it, then:

```bash
tccutil reset Accessibility local.pedals; tccutil reset AppleEvents local.pedals
```

```bash
rm -rf ~/Applications/Pedals.app ~/Library/Application\ Support/Pedals ~/Library/Logs/Pedals.log; defaults delete local.pedals
```

```bash
security delete-keychain ~/Library/Keychains/pedals-signing.keychain-db
```

## Why these keys

macOS uses F14 and F15 for display brightness. With F18 on the right pedal, Zoom beeped at every press, whatever shortcut was set, so that pedal sends F19.

## Credits and licence

Radoslav Gerganov's [footswitch](https://github.com/rgerganov/footswitch) does the work of programming the pedal, through [hidapi](https://github.com/libusb/hidapi). Neither is included here; each has its own licence.

The code in this repository is under the [MIT licence](LICENSE). It isn't affiliated with the pedal's maker or seller.
