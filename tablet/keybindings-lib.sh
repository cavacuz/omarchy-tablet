#!/bin/bash
# keybindings-lib.sh — shared helpers for the tablet keybinding block in
# bindings.lua (sourced by keybindings-apply.sh, keybindings-set.sh and
# tablet-companion-uninstall.sh). Not meant to be run directly.

KB_BEGIN="-- BEGIN tablet-companion keybindings (managed — edit via the bar-widget gear or tablet-keybindings.conf)"
KB_END="-- END tablet-companion keybindings"

# kb_to_hypr MODS+KEY → prints "MOD1 + MOD2 + KEY"; returns 1 when invalid.
# Accepted: zero or more of SUPER SHIFT CTRL CONTROL ALT (any case),
# followed by exactly one key: a Hyprland key name ([A-Za-z0-9_]+, e.g.
# T, F1, comma, XF86AudioMute) or code:N / mouse:N.
kb_to_hypr() {
  local raw=$1 out="" part n i
  [[ -n $raw && $raw != *++* && $raw != +* && $raw != *+ ]] || return 1
  local -a parts
  IFS='+' read -r -a parts <<<"$raw"
  n=${#parts[@]}
  (( n >= 1 && n <= 5 )) || return 1
  for (( i = 0; i < n; i++ )); do
    part=${parts[i]}
    if (( i < n - 1 )); then
      case ${part^^} in
        SUPER|SHIFT|CTRL|CONTROL|ALT) part=${part^^} ;;
        *) return 1 ;;
      esac
    else
      case ${part^^} in
        SUPER|SHIFT|CTRL|CONTROL|ALT) return 1 ;;  # a key is required
      esac
      [[ $part =~ ^[A-Za-z0-9_]+$ || $part =~ ^(code|mouse):[0-9]+$ ]] || return 1
    fi
    out="${out:+$out + }$part"
  done
  printf '%s' "$out"
}

# kb_strip FILE → prints FILE without the plugin's keybinding block.
#  - With markers: drops BEGIN..END (and the blank lines right before
#    BEGIN). A BEGIN without END is an error (exit 2) — nothing is guessed.
#  - Without markers (0.3.6 and older): drops only lines EXACTLY matching
#    what those versions generated. User lines that call the same scripts
#    with other wording are kept.
kb_strip() {
  local file=$1
  awk -v begin="$KB_BEGIN" -v end="$KB_END" '
    BEGIN { has = 0 }
    FNR == NR { if ($0 == begin) has = 1; next }
    has {
      if (inblk) { if ($0 == end) inblk = 0; next }
      if ($0 == begin) { inblk = 1; blanks = ""; next }
      if ($0 ~ /^[[:space:]]*$/) { blanks = blanks $0 "\n"; next }
      printf "%s", blanks; blanks = ""; print; next
    }
    /^-- Tablet mode \+ OSK \(tablet-(kbd|companion) package — .*\)\.?$/ { next }
    /^o\.bind\("[A-Za-z0-9_: +]*", "(Tablet mode toggle|On-screen keyboard|Finger touch toggle)", "~\/\.config\/hypr\/scripts\/(tablet-mode\.sh toggle|osk-toggle\.sh|touch-toggle\.sh toggle)"\)$/ { next }
    { print }
    END {
      if (inblk) exit 2
      printf "%s", blanks
    }
  ' "$file" "$file"
}

# kb_has_block FILE → 0 when the plugin block (or legacy lines) exist.
kb_has_block() {
  local file=$1
  [[ -f $file ]] || return 1
  grep -qxF -e "$KB_BEGIN" "$file" && return 0
  ! cmp -s <(kb_strip "$file") "$file"
}
