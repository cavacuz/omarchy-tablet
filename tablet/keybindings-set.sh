#!/bin/bash
# keybindings-set.sh — write tablet keybindings to conf and apply them live.
# Usage: keybindings-set.sh TABLET_KEYS OSK_KEYS PEN_KEYS
# Each argument is MODS+KEY (e.g. SUPER+SHIFT+T). Use "" to keep a value.
# Values are validated before anything is written (see keybindings-lib.sh).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF="$HOME/.config/hypr/tablet-keybindings.conf"
APPLY="$SCRIPT_DIR/keybindings-apply.sh"
# shellcheck source=tablet/keybindings-lib.sh
source "$SCRIPT_DIR/keybindings-lib.sh"

if [[ $# -ne 3 ]]; then
  echo "usage: keybindings-set.sh TABLET_KEYS OSK_KEYS PEN_KEYS" >&2
  exit 1
fi

current() {
  [[ -f $CONF ]] || return 0
  sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*\([^#[:space:]]*\).*/\1/p" "$CONF" | tail -n 1
}

declare -A DEFAULTS=([tablet_toggle]=SUPER+SHIFT+T [osk_toggle]=SUPER+B [pen_toggle]=SUPER+SHIFT+P)
NAMES=(tablet_toggle osk_toggle pen_toggle)
ARGS=("$1" "$2" "$3")
declare -A VALUES
for i in 0 1 2; do
  n=${NAMES[i]}
  v=$(tr -d '[:space:]' <<<"${ARGS[i]}")
  [[ -z $v ]] && v=$(current "$n")
  [[ -z $v ]] && v=${DEFAULTS[$n]}
  if ! kb_to_hypr "$v" >/dev/null; then
    echo "keybindings-set: invalid $n '$v' — use MODS+KEY with SUPER/SHIFT/CTRL/ALT and one key (e.g. SUPER+SHIFT+T)" >&2
    exit 1
  fi
  VALUES[$n]=$v
done

mkdir -p "$(dirname "$CONF")"
TMP=$(mktemp "$CONF.tmp.XXXXXX")
cat > "$TMP" <<EOF
# tablet keybindings — format: NAME=MODS+KEY
# MODS: SUPER, SHIFT, CTRL, ALT (combine with +) · KEY: Hyprland key name
tablet_toggle=${VALUES[tablet_toggle]}
osk_toggle=${VALUES[osk_toggle]}
pen_toggle=${VALUES[pen_toggle]}
EOF
chmod 644 "$TMP"
mv -f "$TMP" "$CONF"

exec "$APPLY"
