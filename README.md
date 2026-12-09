<img src="app/assets/icon/icon.png" alt="" width="96" align="right">

# Wireless Remote

Control your PC from your phone over Bluetooth: touchpad, typing with the
phone keyboard plus lockable PC keys (Super, Ctrl, Alt...), a cursor
joystick, volume (including the phone's hardware volume buttons), screen
brightness, media keys, and scripts.

```
wireless-remote/
├── app/                 Flutter app (Android) + the PC agent it talks to
│   ├── lib/             Flutter UI and Bluetooth client
│   ├── android/         Native Kotlin: RFCOMM socket + volume-key capture
│   └── pc_agent/        Python agent that runs on the PC
├── hardware/            (future) ESP32 build
├── release-notes/       Notes for each GitHub release (v0.1.0.md, ...)
├── tool/release.sh      Builds the signed APKs for a release (see RELEASING.md)
├── RELEASING.md         How to make a release
├── LICENSE              MIT
└── README.md
```

## How it works

```
 Phone (Flutter app)  ── Bluetooth Classic RFCOMM ──▶  PC (pc_agent/agent.py)
   touchpad / keys                                       uinput virtual mouse + keyboard
   volume buttons      ◀── JSON lines both ways ──▶     wpctl / pactl  (volume)
   scripts tab                                           logind/ddcutil (brightness)
                                                         playerctl      (media)
                                                         config.toml + custom_scripts.json
```

- The agent registers a Bluetooth service (UUID `7a3e1c52-6f0b-4b8e-9d21-5c4f0e8a9b13`)
  with BlueZ. The app finds it by that UUID on an already-paired PC, so you
  never pick channels or ports.
- Only paired devices can connect. You can set an optional PIN on top of that.
- Pointer and keyboard input goes through Linux `uinput`, so it works on
  Wayland (Hyprland, GNOME, KDE) and on X11.
- Scripts come from the PC's `config.toml` (read-only on the phone) plus
  custom scripts you create in the app, which are stored on the PC. You can
  turn off custom scripts with `allow_custom_scripts = false`.

## Features

| Tab      | What it does |
|----------|--------------|
| Touchpad | 1-finger move, tap = left click, 2-finger tap = right click, 3-finger tap = middle click, 2-finger drag = scroll (vertical and horizontal), tap then touch-and-drag = drag. Left, middle and right buttons below the pad (hold to drag). |
| Keyboard | Opens the phone keyboard automatically, and whatever you type goes to the PC (Enter doesn't close the keyboard). Buttons for keys a phone keyboard lacks: Esc, Tab, Caps, Del, Shift, Ctrl, Super, Alt. Also an arrow pad with a cursor joystick in the middle (push to move the cursor, faster the further you push; tap to click) and shortcut chips. |
| System   | Screen brightness (slider and buttons), volume up/down/mute with the PC's current level, play/pause, next, previous. |
| Scripts  | Runs scripts and shows exit status and output. Lock, suspend and shutdown are in a separate **Power** section and always ask for confirmation. **New script** creates a custom script on the PC; custom scripts can be edited or deleted from the ⋮ menu. |

**Key buttons**: a tap presses the key once. Holding it for about half a second
locks the key down on the PC (it turns highlighted and shows a lock).

- *Combo*: hold Super until it locks, then type `r` on the phone keyboard to
  send Super+R. Typing anything on the phone keyboard releases all locks
  afterwards.
- *Repeat*: tapping other on-screen buttons (Tab, arrows, shortcuts) keeps the
  locks, so Alt (locked) + Tab, Tab, Tab cycles windows on desktops that support it. Tap Alt to release.
- Locked keys also apply to touchpad clicks, e.g. Super locked + drag moves
  windows in Hyprland.
- *Unlock*: tap a locked key.
- If the phone disconnects, the PC releases every held key and button.

While connected and the app is open, the **phone volume buttons change the PC
volume** instead of the phone's (you can turn this off in Settings). Settings
also has pointer and scroll speed, natural scrolling, keep-screen-on, and a PIN.

## Setup

### 1. PC (Linux with BlueZ)

Requirements: `python` 3.11+, `python-evdev`, `python-dbus`, `python-gobject`
(Arch: `sudo pacman -S python-evdev python-dbus python-gobject`).
Optional: `wpctl` (PipeWire) or `pactl` for volume, `playerctl` for media,
`wtype` for typing non-ASCII characters on Wayland, `ddcutil` for the
brightness of external monitors. Laptop screens work out of the box through
systemd-logind, with no root needed.

The agent runs as a systemd user service that starts with your session.
Run these from the `wireless-remote/` folder as your normal user, not with sudo.

**Install** (sets it up, starts it now and with every login):

```bash
app/pc_agent/install.sh
```

The script checks the Python modules, writes the service pointing at this
folder, and starts it. The first time, it also asks for your sudo password to
give your user access to `/dev/uinput` (virtual mouse and keyboard). After that
step, log out and back in once; the service then starts on its own. If you
move the repo, run `install.sh` again.

**Status and logs:**

```bash
systemctl --user status wireless-remote-agent       # running? last log lines
journalctl --user -u wireless-remote-agent -f       # follow the logs live
journalctl --user -u wireless-remote-agent -b       # all logs since boot
```

**Restart** (after editing `config.toml`, e.g. PIN, channel or backlight):

```bash
systemctl --user restart wireless-remote-agent
```

Script changes don't need a restart: pull down on the Scripts tab in the app.

**Stop / start without uninstalling:**

```bash
systemctl --user stop wireless-remote-agent
systemctl --user start wireless-remote-agent
```

**Uninstall** (stops the service and removes it):

```bash
app/pc_agent/install.sh --uninstall
```

This leaves the `/dev/uinput` permission in place, so reinstalling won't need
sudo. To remove that too:

```bash
sudo rm /etc/udev/rules.d/99-wireless-remote-uinput.rules /etc/modules-load.d/wireless-remote-uinput.conf
sudo gpasswd -d $USER input
```

**Run it by hand instead** (e.g. for debugging; stop the service first):

```bash
python3 app/pc_agent/agent.py -v
```

### 2. Pair phone and PC (once)

On the PC:

```bash
bluetoothctl
  power on
  pairable on
  discoverable on
```

Then on the phone, go to Settings › Bluetooth, pair with the PC, and confirm
the passkey on both. Back in `bluetoothctl`, run `trust <phone MAC>` so the
phone can reconnect without prompts. Any desktop Bluetooth manager (blueman,
GNOME/KDE settings) works too.

### 3. Phone app (Android)

Download an APK from the
[latest release](https://github.com/itsdannydev/wireless-remote/releases):
`arm64-v8a` for most phones, or `universal` if unsure. Install it (allow
installing from unknown sources).

Or build it yourself:

```bash
cd app
flutter run            # phone connected via USB debugging
# or
flutter build apk --debug && adb install build/app/outputs/flutter-apk/app-debug.apk
```

(Release builds need the signing key; see [RELEASING.md](RELEASING.md).)

Open the app, allow the Bluetooth permission, and tap your PC in the list.

## Scripts

**From the phone:** go to the Scripts tab, tap **New script**, then enter a
name and a shell command. It's saved on the PC in
`~/.config/wireless-remote/custom_scripts.json`. These run as your user, so
anyone who can connect (a paired phone, plus the PIN if you set one) can run
any command. Set `allow_custom_scripts = false` in the config to disable them.

**On the PC:** edit `app/pc_agent/config.toml`, or copy it to
`~/.config/wireless-remote/config.toml` (that copy takes priority).
Scripts defined there show up read-only on the phone:

```toml
[[scripts]]
id = "screenshot"
name = "Screenshot"
command = "grim ~/Pictures/$(date +%s).png"

[[scripts]]
id = "shutdown"
name = "Shut down"
command = "systemctl poweroff"
confirm = true        # the phone asks before running
# group = "Power"     # own section in the app; Power scripts always ask first
# detach = true       # for GUI apps: start and don't wait
# timeout = 30        # seconds
```

Pull down on the Scripts tab to reload. The agent rereads the config, so you
don't need to restart it.

## Protocol

Newline-delimited JSON over RFCOMM, one object per line, UTF-8. It is designed
to be simple enough for an ESP32 to speak too.

Phone → PC:

| type           | fields                                                  |
|----------------|---------------------------------------------------------|
| `hello`        | `v`, `pin` (must be sent first)                         |
| `move`         | `dx`, `dy` (pixels, ints)                               |
| `scroll`       | `dx`, `dy` (hi-res wheel units, 120 = one notch; +dy = up, +dx = right) |
| `button`       | `button`: left/right/middle, `action`: click/down/up    |
| `key`          | `key` (evdev name without `KEY_`, e.g. `enter`, `f5`, `c`, `leftmeta`), `action`: tap (default, with optional `mods`: [`ctrl`,`alt`,`shift`,`super`]) / down / up |
| `text`         | `text`                                                  |
| `volume`       | `action`: up/down/mute                                  |
| `media`        | `action`: play_pause/next/previous/stop                 |
| `brightness`   | `action`: up/down/set, `level` 0-100 for set            |
| `list_scripts` | none                                                    |
| `run_script`   | `id`                                                    |
| `save_script`  | `script`: {`id`? (omit to create), `name`, `command`, `description`, `confirm`, `detach`} |
| `delete_script`| `id` (custom scripts only)                              |
| `ping`         | none                                                    |

PC → phone: `hello` (`name`, `scripts`, `allow_custom`, `volume`, `brightness`),
`scripts` (`items`, `allow_custom`), `script_saved` (`id`), `volume` (`level`,
`muted`), `brightness` (`level`), `script_result` (`id`, `ok`, `code`,
`output`), `error` (`message`), `pong`.

Debugging without a phone: `python3 app/pc_agent/agent.py --tcp 8765` serves
the same protocol on `127.0.0.1:8765` (localhost only). Then:

```bash
nc 127.0.0.1 8765
{"type":"hello","pin":""}
{"type":"move","dx":50,"dy":0}
```

## Troubleshooting

- **"Could not reach the PC agent"**: check that the agent is running
  (`systemctl --user status wireless-remote-agent`) and that its log says
  *Bluetooth service registered*, and that the PC shows up as paired on
  the phone. If you paired before the agent ever ran, try again after starting
  it.
- **Channel 22 already in use**: set `channel = 23` (any value from 1 to 30)
  in the config and restart the agent. The phone finds the channel
  automatically.
- **Cannot open /dev/uinput**: run `app/pc_agent/install.sh`, then log out
  and back in.
- **No brightness section in the app**: the PC has no `/sys/class/backlight`
  device and `ddcutil` isn't installed. If the wrong panel is picked, set
  `backlight = "<name>"` in the config.
- **Scripts that open windows do nothing under systemd**: import your session
  environment. On Hyprland add
  `exec-once = systemctl --user import-environment WAYLAND_DISPLAY DISPLAY XDG_CURRENT_DESKTOP`
  to `hyprland.conf`. `install.sh` prints this hint when it's needed.

## Roadmap

- `hardware/`: ESP32 build (see `hardware/README.md`)
- Windows/macOS backends for the agent
- BLE transport (needed for ESP32-S3/C3, which have no Bluetooth Classic)
