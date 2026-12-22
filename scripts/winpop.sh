#!/usr/bin/env bash
# winpop.sh — переключение режима «Поверх всех окон» (Super+O) с умным сжатием в четверть экрана.
# - Если окно уже компактное (<= четверти экрана), закрепляет его поверх всех окон на текущем месте.
# - Если окно большое/развёрнутое, запоминает его прежнюю геометрию, аккуратно сжимает в четверть (правый нижний угол)
#   с учётом рамок и заголовка Hyprbars и закрепляет поверх всех окон (float=on + pin).
# - Закреплённое окно можно свободно менять в размере мышкой и перемещать по углам через Super+стрелки (winsnap.sh).
# - Повторное нажатие Super+O снимает закрепление и возвращает прежний размер (если окно сжималось автоматически).
# Использование: winpop.sh [TL|TR|BL|BR]
set -euo pipefail

default_corner=${1:-BR}
TOL=12
umask 077
dir="${XDG_RUNTIME_DIR:?}/hypr-winpop/${HYPRLAND_INSTANCE_SIGNATURE:?}"
mkdir -p -- "$dir"
exec 9>"$dir/lock"
flock 9

dispatch() {
  local reply
  reply=$(hyprctl dispatch "$1")
  if [[ $reply != ok ]]; then
    printf '%s\n' "$reply" >&2
    return 1
  fi
}

win=$(hyprctl activewindow -j)
addr=$(jq -r '.address // empty' <<<"$win")
[[ $addr =~ ^0x[[:xdigit:]]+$ ]] || exit 0
printf -v selector '"address:%s"' "$addr"

pinned=$(jq -r '.pinned // false' <<<"$win")
floating=$(jq -r '.floating // false' <<<"$win")
fullscreen=$(jq -r '.fullscreen // 0' <<<"$win")
mon=$(jq -r '.monitor' <<<"$win")
read -r WX WY WW WH < <(jq -r '"\(.at[0]) \(.at[1]) \(.size[0]) \(.size[1])"' <<<"$win")

mons=$(hyprctl monitors -j)
state_file="$dir/$addr"

mon_geom() {
  jq -r --argjson id "$1" '.[] | select(.id == $id)
    | (if .transform % 2 == 1 then [.height, .width] else [.width, .height] end) as [$w, $h]
    | "\(.x + .reserved[0]) \(.y + .reserved[1]) \(($w / .scale | floor) - .reserved[0] - .reserved[2]) \(($h / .scale | floor) - .reserved[1] - .reserved[3])"' <<<"$mons"
}

frame_insets() {
  local raw decorations border=0 title=0
  if raw=$(hyprctl wininsets "$addr" 2>/dev/null) && [[ $raw =~ ^([0-9]+)[[:space:]]+([0-9]+)[[:space:]]+([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
    printf '%s %s %s %s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
    return 0
  fi
  decorations=$(hyprctl -j decorations "address:$addr")
  if jq -e 'any(.[]; .decorationName == "Border")' <<<"$decorations" >/dev/null; then
    border=$(hyprctl -j getoption general:border_size | jq -r '.int // 0')
  fi
  if jq -e 'any(.[]; .decorationName == "Hyprbar")' <<<"$decorations" >/dev/null &&
     hyprctl -j getoption plugin:hyprbars:enabled | jq -e '.bool == true' >/dev/null &&
     ! jq -e 'any(.tags[]?; test("^pip\\*?$"))' <<<"$win" >/dev/null; then
    title=$(hyprctl -j getoption plugin:hyprbars:bar_height | jq -r '.int // 0')
  fi
  printf '%s %s %s %s\n' "$border" "$(( border + title ))" "$border" "$border"
}

geometry() {
  dispatch "hl.dsp.window.resize({window=$selector, x=$3, y=$4, relative=false})"
  dispatch "hl.dsp.window.move({window=$selector, x=$1, y=$2, relative=false})"
  dispatch "hl.dsp.window.bring_to_top()"
}

if [[ $pinned == true ]]; then
  dispatch "hl.dsp.window.pin({window=$selector})"
  dispatch "hl.dsp.window.tag({window=$selector, tag=\"-pop\"})"

  if [[ -f $state_file ]]; then
    read -r WAS_FLOAT DID_RESIZE RX RY RW RH RMON < "$state_file" || true
    rm -f "$state_file"
    if [[ ${WAS_FLOAT:-true} == false ]]; then
      dispatch "hl.dsp.window.float({window=$selector, action=\"off\"})"
    elif [[ ${DID_RESIZE:-0} == 1 ]] && (( RW > 0 && RH > 0 )); then
      local il it ir ib
      read -r MX MY MW MH < <(mon_geom "$mon")
      read -r il it ir ib < <(frame_insets)
      if [[ ${RMON:-$mon} != "$mon" ]]; then
        RX=$(( MX + (MW - RW) / 2 ))
        RY=$(( MY + it + (MH - it - ib - RH) / 2 ))
      fi
      (( RY < MY + it )) && RY=$(( MY + it ))
      geometry "$RX" "$RY" "$RW" "$RH"
    fi
  fi
  exit 0
fi

# Pinning active window
if [[ $fullscreen != 0 ]]; then
  dispatch "hl.dsp.window.fullscreen_state({window=$selector, internal=0, client=0, action=\"set\"})"
fi

# Explicitly force floating ON (never toggle, so already-floating windows don't become tiled!)
if [[ $floating != true ]]; then
  dispatch "hl.dsp.window.float({window=$selector, action=\"on\"})"
fi

read -r MX MY MW MH < <(mon_geom "$mon")
hw=$(( MW / 2 ))
hh=$(( MH / 2 ))

did_resize=0
# Keep current geometry if already floating and quarter-sized (or smaller)
if [[ $floating == true && $fullscreen == 0 ]] && (( WW <= hw + TOL && WH <= (MH * 55 / 100) )); then
  did_resize=0
else
  did_resize=1
  read -r il it ir ib < <(frame_insets)
  case "$default_corner" in
    TL) x=$MX          y=$MY          w=$hw          h=$hh ;;
    TR) x=$(( MX+hw )) y=$MY          w=$(( MW-hw )) h=$hh ;;
    BL) x=$MX          y=$(( MY+hh )) w=$hw          h=$(( MH-hh )) ;;
    *)  x=$(( MX+hw )) y=$(( MY+hh )) w=$(( MW-hw )) h=$(( MH-hh )) ;;
  esac
  x=$(( x + il ))
  y=$(( y + it ))
  w=$(( w - il - ir ))
  h=$(( h - it - ib ))
  if (( w > 0 && h > 0 )); then
    geometry "$x" "$y" "$w" "$h"
  fi
fi

printf '%s %s %s %s %s %s %s\n' "$floating" "$did_resize" "$WX" "$WY" "$WW" "$WH" "$mon" > "$state_file"

dispatch "hl.dsp.window.pin({window=$selector})"
dispatch "hl.dsp.window.alter_zorder({window=$selector, mode=\"top\"})"
dispatch "hl.dsp.window.tag({window=$selector, tag=\"+pop\"})"
