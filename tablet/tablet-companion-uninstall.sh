#!/bin/bash
# tablet-companion-uninstall — remove the per-user tablet-companion setup.
# Reverses install.sh: units, post-update hook, installed files, the
# additive wiring blocks (backed up first — your own content is never
# touched), state files, private logs, and the usage-guide window.
# Idempotent: missing files are skipped. No system/AUR package is
# installed by this plugin, so nothing to remove there.
# Usage: tablet-companion-uninstall
set -u

HYPR="$HOME/.config/hypr"
SCRIPTS="$HYPR/scripts"
UNITDIR="$HOME/.config/systemd/user"
HOOKDIR="$HOME/.config/omarchy/hooks/post-update.d"
STATE="$HOME/.local/state/omarchy/toggles/hypr"
LOG_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/tablet-companion"
DEPLOY_DIR="$HOME/.local/state/omarchy-tablet"

say() { echo "-- $1"; }

# Load the keybinding-block helpers now: step 4 deletes the installed copy.
KB_LIB=""
for _c in "$(dirname "${BASH_SOURCE[0]}")/keybindings-lib.sh" \
          "$HOME/.config/omarchy/plugins/cavacuz.tablet/tablet/keybindings-lib.sh"; do
  [[ -f $_c ]] && { KB_LIB=$_c; break; }
done
# shellcheck source=tablet/keybindings-lib.sh
[[ -n $KB_LIB ]] && source "$KB_LIB"

# 1. Stop + disable + remove the units
say "units"
for u in auto-rotate.service lisgd-gestures.service touch-cursor.service; do
  systemctl --user disable --now "$u" >/dev/null 2>&1 && echo "  disabled $u" || true
done
rm -f "$UNITDIR/auto-rotate.service" "$UNITDIR/lisgd-gestures.service" \
      "$UNITDIR/touch-cursor.service"
systemctl --user daemon-reload
echo "  unit files removed"

# 2. Remove the post-update hook
rm -f "$HOOKDIR/tablet-verify.hook" && echo "hook removed"

# 3. Close the usage-guide window + SAM OSK if open
pkill -f "title=SAM OSK Usage" 2>/dev/null || true
pkill -f "custom-kbd" 2>/dev/null || true

# 4. Remove the installed files (exact list — your own files stay)
say "files"
for f in tablet-mode.sh tablet-modwait.py tablet-auto-exit.py touch-gestures.sh \
         auto-rotate.sh touch-cursor.py touch-toggle.sh osk-toggle.sh \
         custom-kbd.py custom-kbd-toggle.sh squeekboard-toggle.sh wvkbd-toggle.sh \
         tablet-verify.sh tablet-verify-interactive.sh tablet-devices.sh \
         page-switch.sh tablet-companion-uninstall.sh keybindings-apply.sh keybindings-set.sh \
         keybindings-lib.sh tablet-services.sh; do
  rm -f "$SCRIPTS/$f"
done
# Remove ONLY the layout this plugin installs (en.json). rmdir then drops
# the dir only if it is now empty — it never follows symlinks and never
# deletes unrelated layouts, so user/other-plugin entries and any
# symlinked layout dir are left untouched.
if [[ ! -L "$HYPR/kbd-layouts" ]]; then
  rm -f "$HYPR/kbd-layouts/en.json"
  rmdir "$HYPR/kbd-layouts" 2>/dev/null || true
else
  echo "  note: kbd-layouts is a symlink — left untouched, no deletion"
fi
rm -rf "$LOG_DIR"
# Deploy marker: left behind, a later reinstall of the same version would
# skip install.sh and find no units (issue #1).
rm -rf "$DEPLOY_DIR"
# Logs written by 0.3.6 and older into Omarchy's shared state dir.
rm -f "$HOME/.local/state/omarchy/touch-cursor.log" \
      "$HOME/.local/state/omarchy/auto-rotate.log"
rm -f "$HYPR/tablet.lua" "$HYPR/tablet-devices.lua"
rm -f "$STATE/osk-backend" "$STATE/tablet-mode-on" "$STATE/touch-off" \
      "$STATE/tablet-draw-on" "$STATE/rotate-lock"
echo "  files removed; only kbd-layouts/en.json was our layout (dir kept if non-empty)"
echo "  note: .bak backups are kept (your restore path)"
echo "  note: kept user-editable state — remove manually if wanted:"
echo "        ~/.config/hypr/tablet-keybindings.conf  (your keybindings)"
echo "        ~/.config/hypr/tablet-devices.conf      (your device overrides)"

# 5. Strip the owned wiring (additive blocks this package added — backed up)
say "wiring"
bak() {
  local f
  local b
  f="$1"
  b="$1.uninstall-backup.$(date +%s)"
  cp "$1" "$b" && echo "  backup: $b"
}

if [[ -f "$HYPR/hyprland.lua" ]] && grep -qE '^[[:space:]]*require\("hypr\.tablet"\)' "$HYPR/hyprland.lua"; then
  bak "$HYPR/hyprland.lua"
  sed -i '/^[[:space:]]*require("hypr\.tablet")$/d' "$HYPR/hyprland.lua"
  echo "  removed: hypr.tablet require"
fi

if [[ -f "$HYPR/bindings.lua" ]]; then
  if [[ -z $KB_LIB ]]; then
    echo "  WARN: keybindings-lib.sh not found — bindings.lua left as is;"
    echo "        delete the 'tablet-companion keybindings' block by hand"
  elif kb_has_block "$HYPR/bindings.lua"; then
    bak "$HYPR/bindings.lua"
    # Drops only the BEGIN..END block (or, for files from 0.3.6 and
    # older, only the exact lines those versions generated). Lines you
    # wrote yourself are kept, even if they call the same scripts.
    TMP=$(mktemp "$HYPR/bindings.lua.tmp.XXXXXX")
    chmod --reference="$HYPR/bindings.lua" "$TMP" 2>/dev/null || chmod 644 "$TMP"
    if ! kb_strip "$HYPR/bindings.lua" >"$TMP"; then
      echo "  WARN: bindings.lua has a BEGIN marker without END — left unchanged"
      rm -f "$TMP"
    elif ! luac -p "$TMP" 2>/dev/null; then
      echo "  WARN: bindings.lua would fail the syntax check after the strip — left unchanged"
      rm -f "$TMP"
    else
      mv -f "$TMP" "$HYPR/bindings.lua"
      echo "  removed: tablet binds block"
      if grep -qE '^[[:space:]]*o\.bind.*(tablet-mode\.sh|osk-toggle\.sh|touch-toggle\.sh)' "$HYPR/bindings.lua"; then
        echo "  note: bindings.lua still has your own binds calling the removed scripts — left untouched"
      fi
    fi
  fi
fi

if [[ -f "$HYPR/input.lua" ]] && grep -qE 'tablet-(companion|kbd) package \(additive standalone block' "$HYPR/input.lua"; then
  bak "$HYPR/input.lua"
  START=$(grep -nE 'tablet-(companion|kbd) package \(additive standalone block' "$HYPR/input.lua" | cut -d: -f1)
  END=$(awk -v s="$START" 'NR>=s && /^\}[)]/{print NR; exit}' "$HYPR/input.lua")
  if [[ -n $START && -n $END ]]; then
    sed -i "${START},${END}d" "$HYPR/input.lua"
    echo "  removed: touchpad settings block"
  fi
fi

# 6. Validate + reload
BAD=0
for f in "$HYPR/hyprland.lua" "$HYPR/bindings.lua" "$HYPR/input.lua"; do
  [[ -f $f ]] && { luac -p "$f" 2>/dev/null || { echo "WARN: $f failed the Lua syntax check — restore from the .uninstall-backup"; BAD=1; }; }
done
hyprctl reload >/dev/null 2>&1 || true

echo
if [[ $BAD -eq 0 ]]; then
  echo "tablet-companion per-user setup removed. Hyprland reloaded."
else
  echo "tablet-companion removed WITH WARNINGS — check the files above."
fi
echo "Also consider:"
echo "  omarchy plugin remove cavacuz.tablet   (the bar widget)"
echo "Note: no system/AUR package is installed by this plugin — the"
echo "AUR package of the original tablet-companion project is unrelated."
echo "Note: Omarchy ships no OSK by default — after this there is no"
echo "on-screen keyboard unless you install an alternative."
