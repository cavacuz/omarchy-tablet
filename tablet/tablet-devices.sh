#!/bin/bash
# tablet-devices.sh — single source of truth for tablet device detection.
# Source this from every tablet script; do NOT hardcode device names.
#
# Provides (exported, refreshed by tablet_detect):
#   TABLET_FINGER          Hyprland touch-device name   (e.g. wacom-hid-5272-finger)
#   TABLET_FINGER_KERNEL   kernel-name pattern for /proc/bus/input/devices
#   TABLET_KBD             internal keyboard (Hyprland name)
#   TABLET_PAD             touchpad (Hyprland name; may be EMPTY)
#   TABLET_OUTPUT          internal display (e.g. eDP-1)
#   _tablet_hyprctl()      hyprctl wrapper (resolves the instance sig if missing)
#   tablet_detect()        re-run detection (call after the compositor is up —
#                          boot-time services may source this module too early)
#
# Detection: hyprctl first, /proc fallback, then user overrides in
# ~/.config/hypr/tablet-devices.conf always win.

# Resolve HYPRLAND_INSTANCE_SIGNATURE for daemon/gesture contexts.
if [[ -z ${HYPRLAND_INSTANCE_SIGNATURE:-} ]]; then
  _sig_dir="/run/user/$(id -u)/hypr"
  _sig=$(ls -t "$_sig_dir" 2>/dev/null | head -n 1)
  [[ -n $_sig ]] && export HYPRLAND_INSTANCE_SIGNATURE="$_sig"
fi

_tablet_hyprctl() {
  command hyprctl "$@" 2>/dev/null
}

tablet_detect() {
  TABLET_FINGER=""
  TABLET_FINGER_KERNEL="finger|touchscreen"
  TABLET_KBD=""
  TABLET_PAD=""
  TABLET_OUTPUT=""

  local _devices_json
  _devices_json=$(_tablet_hyprctl -j devices)
  if [[ -n $_devices_json ]]; then
    # Touch: hyprctl's own touch category is authoritative when populated.
    TABLET_FINGER=$(jq -r '.touch[]?.name // empty' <<<"$_devices_json" | head -n 1)
    # Touchpad: the touchpads category can be empty even when a pad exists;
    # scan every category for a *-touchpad name instead.
    TABLET_PAD=$(jq -r '.. | .name? // empty' <<<"$_devices_json" \
      | grep -- '-touchpad$' | head -n 1)
    # Keyboard: prefer the generic internal AT keyboard name, else first
    # keyboard that isn't a button/hid-event/virtual device.
    TABLET_KBD=$(jq -r '.keyboards[]?.name // empty' <<<"$_devices_json" \
      | grep -x 'at-translated-set-2-keyboard' | head -n 1)
    if [[ -z $TABLET_KBD ]]; then
      TABLET_KBD=$(jq -r '.keyboards[]?.name // empty' <<<"$_devices_json" \
        | grep -viE 'button|video-bus|intel-hid|virtual|power|sleep' | head -n 1)
    fi
  fi

  # Kernel-name fallback: derive the Hyprland name from /proc when hyprctl
  # gave nothing (early boot, compositor restart windows).
  if [[ -z $TABLET_FINGER && -r /proc/bus/input/devices ]]; then
    local _kname
    _kname=$(grep -iE "N:.*($TABLET_FINGER_KERNEL)" /proc/bus/input/devices 2>/dev/null \
      | grep -viE 'touchpad|pad' | head -n 1 | sed 's/^N: Name="//; s/"$//')
    if [[ -n $_kname ]]; then
      TABLET_FINGER_KERNEL=$(printf '%s' "$_kname" | sed 's/[][\.*^$()+{}?]/./g')
      TABLET_FINGER=$(printf '%s' "$_kname" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9]/-/g')
    fi
  fi

  # Gesture-node pattern fallback: the default "finger|touchscreen" misses
  # controllers whose kernel name carries no such word (e.g. FTSC1015:00,
  # ELAN9009:00). Derive the first alnum word of the detected name and use
  # it only if it actually matches a non-pad input in /proc.
  if [[ -n $TABLET_FINGER && -r /proc/bus/input/devices ]]; then
    local _derived made _hit
    _derived=$(printf '%s' "$TABLET_FINGER" | tr '[:upper:]' '[:lower:]')
    _derived=${_derived%%[^a-z0-9]*}
    if [[ -n $_derived ]]; then
      made=0
      _hit=$(grep -iE "N:.*($_derived)" /proc/bus/input/devices 2>/dev/null \
        | grep -viE 'touchpad|pad|unknown' | head -n 1)
      [[ -n $_hit ]] && made=1
      if (( made )); then
        TABLET_FINGER_KERNEL=$(printf '%s' "$_derived" | sed 's/[][\.*^$()+{}?]/./g')
      fi
    fi
  fi

  TABLET_OUTPUT=$(_tablet_hyprctl -j monitors | jq -r '.[]?.name // empty' | grep -m1 '^eDP')
  [[ -n $TABLET_OUTPUT ]] || TABLET_OUTPUT=$(_tablet_hyprctl -j monitors | jq -r '.[]?.name // empty' | head -n 1)

  # User overrides always win (pin names on unusual hardware). Re-applied
  # on every detect so lazy re-detection never clobbers a pinned name.
  # Parsed, never sourced: only KEY=value / KEY="value" lines for the
  # four known keys are read, so the file cannot run shell code.
  local _override="$HOME/.config/hypr/tablet-devices.conf"
  if [[ -f $_override ]]; then
    local _line _key _val
    while IFS= read -r _line || [[ -n $_line ]]; do
      [[ $_line =~ ^[[:space:]]*(TABLET_FINGER|TABLET_OUTPUT|TABLET_KBD|TABLET_PAD)=(.*)$ ]] || continue
      _key=${BASH_REMATCH[1]}
      _val=${BASH_REMATCH[2]}
      _val=${_val%%[[:space:]]#*}          # trailing comment
      _val=${_val%"${_val##*[![:space:]]}"} # trailing whitespace
      if [[ $_val =~ ^\"(.*)\"$ || $_val =~ ^\'(.*)\'$ ]]; then
        _val=${BASH_REMATCH[1]}
      fi
      printf -v "$_key" '%s' "$_val"
    done <"$_override"
  fi

  # Every name below is interpolated into `hyprctl eval` Lua strings and
  # the generated tablet-devices.lua: allow only the characters real
  # device/output names use. Anything else is dropped (treated as absent).
  local _v
  for _v in TABLET_FINGER TABLET_OUTPUT TABLET_KBD TABLET_PAD; do
    if [[ -n ${!_v} ]] && ! tablet_valid_name "${!_v}"; then
      echo "tablet-devices: ignoring invalid $_v value (allowed: A-Z a-z 0-9 . _ : -)" >&2
      printf -v "$_v" '%s' ""
    fi
  done

  export TABLET_FINGER TABLET_FINGER_KERNEL TABLET_KBD TABLET_PAD TABLET_OUTPUT
}

# Device / output names: letters, digits, '.', '_', ':', '-' only.
tablet_valid_name() {
  [[ $1 =~ ^[A-Za-z0-9._:-]+$ ]]
}

# Best-effort detect at source time; consumers in boot-time services
# (auto-rotate) call tablet_detect again once the compositor is reachable.
tablet_detect
