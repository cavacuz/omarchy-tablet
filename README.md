# Convertible Tablet + SAM OSK

**For the moments your laptop becomes a tablet** — presenting, notes in
meetings, reading, watching, or just lounging with touch. Built for 2-in-1
**convertible laptops** on **Omarchy / Hyprland** (Arch-based, Wayland),
especially machines without a working kernel fold/tablet-mode switch:
fold the laptop, get a touch-first desktop.

**What you get:**

- **SAM OSK** — from-scratch GTK4 on-screen keyboard: Shift latch +
  Caps double-tap, symbols page, hold-repeat, split thumb layout (`⇄`),
  **never steals focus**
- **Tablet mode** — internal keyboard + touchpad off, auto-rotate via
  accelerometer, orientation-aware gestures, double-tap cursor warp +
  window focus
- **Page scrolling** — 3-finger swipes switch workspaces (scrolling-layout
  pages) in any mode
- **Self-healing** — device auto-detection (override file for odd
  hardware), health check with interactive repair, post-update
  protection hook

**Support & limitations:** Omarchy 4.x / Hyprland (Wayland) — X11 and
other compositors untested. Touch digitizer required. **Pen:**
palm-rejection toggle only today — full pen support is a parked future
update. **Omarchy ships no OSK by default** — installing this gives you
one. **No fold signal, no auto-entry:** this hardware class reports no
kernel tablet-mode switch, so folding cannot auto-trigger tablet mode —
and orientation heuristics can't tell folding apart from tent mode or
sideways reading (they'd falsely disable your keyboard). Tablet mode is
one tap away (`SUPER+SHIFT+T` or the bar widget); the screen still
auto-rotates when you fold.

- **License:** GPL-3.0 (see `LICENSE`)
- **Bar widget included** — a single control (tablet icon → popup with the
  tablet-mode toggle, auto-rotate lock, and keybinding editor), no separate
  repo needed

## Install

**As an Omarchy plugin** (preferred on Omarchy):

```bash
omarchy plugin add https://github.com/cavacuz/omarchy-tablet.git --enable
```

`omarchy plugin add` clones the repo into
`~/.config/omarchy/plugins/cavacuz.tablet/` and validates it against the
plugin manifest schema. The bundled `Service.qml` deploys the stack on
first shell load (idempotent — runs `install.sh --no-sudo --quiet`,
which installs files + systemd units and enables the services), and
again once after `omarchy plugin update` brings a new version (the
deploy marker records the manifest version; running services are
restarted onto the new files). On every shell load it keeps the
services whose dependencies are present enabled — the optional ones
(see *Optional features*) switch on once their package is installed.
No manual setup is needed on a stock Omarchy. The first deploy sends one
notification saying what was set up and how to remove it (run
`tablet-companion-uninstall` before `omarchy plugin remove` — see
*Restore / safety*). If the plugin was added without `--enable`:

```bash
omarchy plugin enable cavacuz.tablet
```

**Standalone** (any Arch-based system):

```bash
git clone https://github.com/cavacuz/omarchy-tablet.git && ./omarchy-tablet/install.sh
```

`install.sh [--no-sudo] [--quiet]`:

The installer is idempotent and backs up anything it replaces. It:

1. Installs missing dependencies from the official repos (with
   `--no-sudo` it only reports them). Missing packages never block the
   install — see *Optional features*.
2. Copies SAM OSK, its layouts, the tablet wiring, systemd units, and the
   report-only post-update hook.
3. Detects your devices (touch / keyboard / touchpad / internal display)
   and writes them to generated files — see *Devices*.
4. Adds only missing owned-file wiring (the `hypr.tablet` require, the
   tablet/OSK binds, the touchpad settings) — additive, never rewriting
   your content. If an anchor is unfamiliar it prints what to paste
   instead of guessing.
5. Pins SAM OSK as the default backend.

Coexistence, not conquest: on machines that already have an OSK it's
left untouched and selectable via `OSK_BACKEND`; on Omarchy — which
ships none — SAM OSK becomes your first.

## Requirements

Tested hardware and how to add your own: see
[`tablet-compatibility.md`](tablet-compatibility.md).

- A **convertible laptop** with a touch digitizer (internal display
  preferred for rotation)
- Arch-based system (Omarchy recommended)
- Core dependencies — all shipped by a stock Omarchy install, so the
  standard `omarchy plugin add … --enable` path needs no manual setup:
  `wtype`, `python-gobject`, `gtk4`, `gtk4-layer-shell`, `jq`
  (the double-tap cursor, auto-rotate and gestures are optional — see
  *Optional features*)
- **Conflicts:** display-layout managers that re-apply a remembered
  layout undo auto-rotation. **Better Displays Pro**
  (`io.github.dragosol.better-displays-pro`) restores transform 0 within
  seconds of a 90° turn, leaving touch rotated against an unrotated
  screen. Disable it on convertibles:
  `omarchy plugin disable io.github.dragosol.better-displays-pro`
  (`tablet-verify.sh` warns when it is enabled)

### Optional features

Three features need something stock Omarchy does not provide. The plugin
installs and works without them; each switches on by itself at the next
shell load once its requirement is met (or run
`~/.config/hypr/scripts/tablet-services.sh`). Until then its service
stays disabled — no restart loops.

| Feature | Needs | How to enable (optional) |
|---|---|---|
| Double-tap cursor | membership in the `input` group (reads the raw touchscreen device) | `sudo usermod -aG input $USER`, then log out and back in |
| Auto-rotate | `iio-sensor-proxy` (`monitor-sensor`) | `sudo pacman -S iio-sensor-proxy` (the standalone `install.sh` without `--no-sudo` does this for you) |
| Touch gestures | `lisgd` + membership in the `input` group | AUR only — never auto-installed (the installer never pulls from the mutable AUR): `yay -S lisgd` or your AUR helper, plus the `input` group as above |

**About the `input` group.** `/dev/input/event*` nodes are readable only
by root and the `input` group. Joining it lets the double-tap cursor and
lisgd read the touchscreen — and it also lets **any program you run read
every raw input device, keystrokes included**. That is the same access a
keylogger needs, so only join it if you are comfortable with that
tradeoff. The plugin never adds you to the group. Without it, the
on-screen keyboard, tablet mode, auto-rotate and the bar widget all work;
the services that need the group stay off, and if one is started anyway
it sends one notification and stops instead of retrying.
`tablet-verify.sh` reports whether the group is active and whether the
running services can actually read the touchscreen.

## Usage

**Bar (plugin mode):** one button (tablet icon) in the bar's right section:

- **tap the icon** — opens a group popup with all controls:
  - **Tablet mode** toggle (highlighted when active)
  - **Auto-rotate lock** toggle (highlighted when locked)
  - **Keybindings** section: edit the three shortcuts (tablet toggle, OSK,
    finger touch) and hit **Save** to apply them live (Hyprland rebinds
    instantly; no shell reload). **Reset** restores defaults. Bindings are
    stored in `~/.config/hypr/tablet-keybindings.conf` so they can also
    be edited by hand.
- The bar icon itself lights up when Tablet Mode is active.

Both toggle buttons mirror the keybindings, so nothing depends on a stored
layout of keynames — if someone re-binds `SUPER+SHIFT+T`, the button still
works.

**Tablet Mode OFF (laptop) — Usage:**

- Open SAM OSK (on-screen keyboard): `SUPER+B`
- Enter Tablet Mode: `SUPER+SHIFT+T` · or tap the bar widget
- Write with a pen (finger pauses): `SUPER+SHIFT+P` · tap again to restore
- Try a different keyboard app: `OSK_BACKEND=squeekboard` / `wvkbd`
  (install one first — Omarchy ships none)

**Tablet Mode ON (touch) — Usage:**

- Close Tablet Mode: 3-finger swipe inward from the **left or right edge**
- Open SAM OSK (on-screen keyboard): swipe up from the **bottom edge**
  · 3-finger up · tap the bar widget
- Switch windows (touch): **double-tap a window** — the cursor jumps
  there and it gains focus
- Move between workspaces: 3-finger swipe left / right

Entering tablet mode: internal keyboard + touchpad off, auto-rotate on,
gestures orientation-aware, touch cursor active.

## Devices (auto-detection)

Device names vary per convertible, so nothing is hardcoded:

- Shell scripts source `tablet-devices.sh`, which detects the touch
  digitizer, internal keyboard, touchpad (if any), and internal display
  via `hyprctl` at runtime.
- `tablet.lua` reads the installer-generated `~/.config/hypr/tablet-devices.lua`.
- **Overrides:** if detection guesses wrong on your hardware, pin names
  in `~/.config/hypr/tablet-devices.conf` (created as a commented
  template on install; it always wins). Find candidate names with
  `hyprctl devices`. The file is parsed, not sourced: only plain
  `TABLET_FINGER="…"` / `TABLET_OUTPUT` / `TABLET_KBD` / `TABLET_PAD`
  lines are read (shell syntax such as `$(…)` or variables is no longer
  evaluated, since 0.3.7).
- Every device name — detected or pinned — must match
  `[A-Za-z0-9._:-]+`; anything else is ignored, because the names are
  placed inside `hyprctl eval` Lua strings and the generated
  `tablet-devices.lua`.

## Health check

`tablet-verify.sh` runs a read-only report (exit 0 = green). Run it with
`--fix` for mechanical repairs only (re-apply the require line, restore
exec bits, regenerate the devices files) — never binding semantics.
`tablet-verify-interactive.sh` runs the check and offers `--fix` only if
problems are found.

The installer also ships a report-only `post-update.d` hook that notifies
(never auto-repairs) if the stack breaks after an Omarchy update.

## Layout

- `kbd/` — SAM OSK: `custom-kbd.py`, `custom-kbd-toggle.sh`,
  `osk-toggle.sh` (backend dispatcher), `layouts/en.json`
- `tablet/` — tablet wiring: `tablet-mode.sh`, `tablet-modwait.py`,
  `tablet-auto-exit.py`, `touch-gestures.sh` (lisgd), `auto-rotate.sh`,
  `touch-cursor.py`, `touch-toggle.sh`, `tablet.lua`,
  `tablet-keybindings.conf` (user-editable shortcut list),
  `keybindings-apply.sh` + `keybindings-set.sh` (live rebind),
  `tablet-devices.sh` (detection), `tablet-verify.sh`,
  `tablet-verify-interactive.sh`, `page-switch.sh` (page scrolling),
  legacy toggles (`squeekboard-`, `wvkbd-`), `units/` (systemd user
  services)
- `hooks/` — `tablet-verify.hook` (report-only post-update check)
- `manifest.json` — Omarchy plugin manifest (kinds `service` + `bar-widget`)
- `Service.qml` — thin shell service: one-time deploy + keeps the unit
  services running (see `omarchy plugin` / IPC target `tablet`)
- `BarWidget.qml` — top-bar buttons: tablet-mode toggle + auto-rotate
  lock (see *Usage*)
- `install.sh` — the installer

## Marketplace / plugin page

- `preview.png` (root) is the card image for the Omarchy plugins page —
  the marketplace optimizes it into card and detail images automatically.
  The source file is `omarchy-tablet.png`. Keep the preview at
  `preview.{png,jpg,jpeg,webp,avif}` (max 50 MB / 40 MP) per the
  marketplace submission rules.

## Acknowledgements

The tablet-wiring architecture, OSK integration, and service layout are
based on [ngek202/tablet-kbd](https://github.com/ngek202/tablet-kbd)
(GPL-3.0) and its companion
[Tablet Toggle](https://github.com/ngek202/tablet-toggle) bar widget.
This project is a clean reimplementation with additional features
(configurable keybindings, single-button group widget, compatibility
list).

## Restore / safety

- The installer backs up anything it replaces (`.bak.<ts>` beside the
  file). To undo a specific file: copy the `.bak` back, then
  `hyprctl reload` (+ `systemctl --user restart` for services).
- Owned-file wiring is additive only; your own Hyprland content is
  never rewritten. In `bindings.lua` the plugin owns only the lines
  between `-- BEGIN tablet-companion keybindings` and
  `-- END tablet-companion keybindings`; saving keybindings from the bar
  widget rewrites only that block, backs up `bindings.lua` first, and
  accepts only `SUPER`/`SHIFT`/`CTRL`/`ALT` plus one key name. Lines you
  wrote yourself are kept even when they call the same scripts.
  (Versions up to 0.3.6 wrote unmarked lines; 0.3.7 moves exactly those
  lines into the block on update.)
- To remove the stack: run `tablet-companion-uninstall` (deployed to
  `~/.config/hypr/scripts/`). It stops and removes the units, the
  post-update hook, and every installed file, strips only the plugin's
  own additive wiring (backed up, syntax-checked), and keeps your
  `bindings.lua` user content intact. Then `omarchy plugin remove
  cavacuz.tablet` to drop the bar widget. **Run the uninstaller first:**
  `omarchy plugin remove` alone deletes only the plugin folder, so the
  services, hook and wiring would stay behind. Note: Omarchy ships no OSK,
  so after removal there is no on-screen keyboard unless you install an
  alternative first (e.g. `sudo pacman -S squeekboard`, then set
  `OSK_BACKEND=squeekboard`) — or keep this stack installed and just
  switch `OSK_BACKEND` when you want a different engine.
