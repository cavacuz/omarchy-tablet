#!/bin/bash
# tablet-services.sh — enable the tablet-companion user services whose
# requirements are met; keep the others stopped + disabled.
#
# All three are optional features (never a deployment blocker — the
# plugin installs and runs on a stock Omarchy without them; they switch
# on by themselves on the next shell load once the requirement is met):
#   touch-cursor.service    needs 'input' group membership
#   auto-rotate.service     needs monitor-sensor (iio-sensor-proxy, official repo)
#   lisgd-gestures.service  needs lisgd (AUR — externally managed, never
#                           auto-installed) AND 'input' group membership
# touch-cursor and lisgd read the raw touchscreen node (/dev/input/eventN,
# root:input 0660). Without the group they could only fail, so they stay
# off and this script says how to turn them on. Membership is a real
# tradeoff: any process running as the user can then read raw input,
# keystrokes included — see README → Optional features.
#
# Usage: tablet-services.sh [--restart]
#   --restart  also restart the running enabled services (after an update).
# Exit 0 unless a unit whose requirements are met could not be enabled.
set -u

RESTART=0
[[ ${1:-} == --restart ]] && RESTART=1

# unit:requirements (space-separated: a command name, or @input)
UNITS=(
  "touch-cursor.service:@input"
  "auto-rotate.service:monitor-sensor"
  "lisgd-gestures.service:lisgd @input"
)

# Input-group state: "ok" (effective in this session), "relogin" (added
# in /etc/group but this session predates it), or "missing".
input_group_state() {
  if id -nG | tr ' ' '\n' | grep -qx input; then
    echo ok
  elif id -nG "$(id -un)" 2>/dev/null | tr ' ' '\n' | grep -qx input; then
    echo relogin
  else
    echo missing
  fi
}

# Prints why a unit cannot run, or nothing when it can.
blocker() {
  local need
  for need in $1; do
    if [[ $need == @input ]]; then
      case $(input_group_state) in
        relogin) echo "you were added to the 'input' group — log out and back in"; return 0 ;;
        missing) echo "needs 'input' group membership (see README → Optional features): sudo usermod -aG input $(id -un), then log out and back in"; return 0 ;;
      esac
    elif ! command -v "$need" >/dev/null 2>&1; then
      echo "needs '$need' (see README → Optional features)"
      return 0
    fi
  done
}

ENABLED=()
RC=0
for entry in "${UNITS[@]}"; do
  u=${entry%%:*}
  need=${entry#*:}
  why=$(blocker "$need")
  if [[ -z $why ]]; then
    if systemctl --user enable --now "$u" >/dev/null 2>&1; then
      echo "OK: enabled $u"
      ENABLED+=("$u")
    else
      echo "WARN: cannot enable $u (see: journalctl --user -u $u)"
      RC=1
    fi
  else
    # Requirement unmet: a started unit would only fail/restart-loop.
    if systemctl --user is-enabled "$u" >/dev/null 2>&1 || \
       systemctl --user is-active "$u" >/dev/null 2>&1; then
      systemctl --user disable --now "$u" >/dev/null 2>&1
    fi
    echo "INFO: $u off — optional; $why"
  fi
done

if (( RESTART )) && (( ${#ENABLED[@]} > 0 )); then
  systemctl --user try-restart "${ENABLED[@]}" && echo "OK: services restarted"
fi

exit "$RC"
