#!/bin/bash
# keybindings-apply.sh — apply tablet keybindings from conf file.
# Reads ~/.config/hypr/tablet-keybindings.conf, regenerates the plugin's
# block in bindings.lua, and reloads Hyprland.
#
# Ownership: the plugin owns ONLY the lines between
#   -- BEGIN tablet-companion keybindings
#   -- END tablet-companion keybindings
# Everything else in bindings.lua is left byte-for-byte as it was, even
# lines that call the same scripts. bindings.lua is backed up before
# every write. Files from 0.3.6 and older have no markers: there, only
# lines exactly matching what those versions generated are migrated.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="$HOME/.config/hypr/tablet-keybindings.conf"
BINDINGS="$HOME/.config/hypr/bindings.lua"
TMP=""

# shellcheck source=tablet/keybindings-lib.sh
source "$SCRIPT_DIR/keybindings-lib.sh"

if [[ ! -f "$CONF" ]]; then
  echo "keybindings-apply: $CONF not found" >&2; exit 1
fi
if [[ ! -f "$BINDINGS" ]]; then
  echo "keybindings-apply: $BINDINGS not found" >&2; exit 1
fi

cleanup() {
  [[ -n $TMP && -f $TMP ]] && rm -f "$TMP"
}
trap cleanup EXIT

# Map conf names to (description, command).
declare -A DESCS CMDS
DESCS[tablet_toggle]="Tablet mode toggle"
CMDS[tablet_toggle]="~/.config/hypr/scripts/tablet-mode.sh toggle"
DESCS[osk_toggle]="On-screen keyboard"
CMDS[osk_toggle]="~/.config/hypr/scripts/osk-toggle.sh"
DESCS[pen_toggle]="Finger touch toggle"
CMDS[pen_toggle]="~/.config/hypr/scripts/touch-toggle.sh toggle"

# Build the new block. Every value is validated (known modifiers + one
# plain key name), so nothing from the conf can break out of the Lua
# string literal.
BLOCK="$KB_BEGIN
-- Tablet mode + OSK (tablet-companion package — editable via the bar-widget gear)."
BAD=0
while IFS='=' read -r name keys || [[ -n $name ]]; do
  name="${name%%#*}"
  name="$(tr -d '[:space:]' <<<"$name")"
  keys="$(tr -d '[:space:]' <<<"${keys:-}")"
  [[ -z "$name" ]] && continue
  [[ -z "${DESCS[$name]+x}" ]] && continue
  if ! hypr_keys=$(kb_to_hypr "$keys"); then
    echo "keybindings-apply: invalid value for $name: '$keys' (expected MODS+KEY, e.g. SUPER+SHIFT+T)" >&2
    BAD=1
    continue
  fi
  BLOCK="${BLOCK}
o.bind(\"${hypr_keys}\", \"${DESCS[$name]}\", \"${CMDS[$name]}\")"
done < "$CONF"
BLOCK="${BLOCK}
$KB_END"
(( BAD )) && { echo "keybindings-apply: bindings.lua left unchanged" >&2; exit 1; }

TMP=$(mktemp "${BINDINGS}.tmp.XXXXXX")
chmod --reference="$BINDINGS" "$TMP" 2>/dev/null || chmod 644 "$TMP"
if ! kb_strip "$BINDINGS" >"$TMP"; then
  echo "keybindings-apply: $BINDINGS has a BEGIN marker without END — fix it by hand; left unchanged" >&2
  exit 1
fi
printf '\n%s\n' "$BLOCK" >>"$TMP"

if ! luac -p "$TMP" 2>/dev/null; then
  echo "keybindings-apply: generated bindings.lua fails syntax check — left unchanged" >&2
  exit 1
fi

if cmp -s "$TMP" "$BINDINGS"; then
  echo "keybindings unchanged"
  exit 0
fi

BAK="$BINDINGS.bak.$(date +%s.%N)"
cp -p "$BINDINGS" "$BAK" || { echo "keybindings-apply: backup failed — left unchanged" >&2; exit 1; }
mv -f "$TMP" "$BINDINGS"
TMP=""
hyprctl reload >/dev/null 2>&1
echo "keybindings applied (backup: $BAK)"
