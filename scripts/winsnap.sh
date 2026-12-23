#!/usr/bin/env bash
# winsnap.sh — поведение Win+стрелки и кнопки разворачивания из Windows для Hyprland.
# Использование: winsnap.sh left|right|up|down|toggle|monleft|monright [0xADDRESS]
set -euo pipefail

cmd=${1:?left|right|up|down|toggle|monleft|monright}
target_addr=${2:-}
TOL=10
umask 077
dir="${XDG_RUNTIME_DIR:?}/hypr-winsnap/${HYPRLAND_INSTANCE_SIGNATURE:?}"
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

if [[ -n $target_addr ]]; then
  [[ $target_addr =~ ^0x[[:xdigit:]]+$ ]] || exit 0
  win=$(hyprctl clients -j | jq -c --arg a "$target_addr" 'first(.[] | select(.address == $a)) // empty')
  [[ -n $win ]] || exit 0
  addr=$target_addr
  printf -v selector '"address:%s"' "$addr"
  dispatch "hl.dsp.focus({window=$selector})"
  dispatch "hl.dsp.window.bring_to_top()"
else
  win=$(hyprctl activewindow -j)
  addr=$(jq -r '.address // empty' <<<"$win")
  [[ $addr =~ ^0x[[:xdigit:]]+$ ]] || exit 0
  printf -v selector '"address:%s"' "$addr"
fi

mons=$(hyprctl monitors -j)
mon=$(jq -r '.monitor' <<<"$win")
ws=$(jq -r '.workspace.name' <<<"$win")
read -r WX WY WW WH < <(jq -r '"\(.at[0]) \(.at[1]) \(.size[0]) \(.size[1])"' <<<"$win")
state_file="$dir/$addr"

STATE=normal RX=0 RY=0 RW=0 RH=0 RMON=$mon RFLOAT=true PX=0 PY=0 PW=0 PH=0
if [[ -f $state_file ]]; then
  read -r STATE RX RY RW RH RMON RFLOAT PX PY PW PH < "$state_file"
fi

move_monitor() {
  local name=$1
  [[ $name =~ ^[[:alnum:]_.-]+$ ]] || return 1
  dispatch "hl.dsp.window.move({window=$selector, monitor=\"$name\"})"
}

geometry() {
  # A same-size resize can race with a move while the client commits its frame.
  if ! jq -e --argjson w "$3" --argjson h "$4" \
      '.floating and .fullscreen == 0 and ((.size[0] - $w) | fabs) <= 1 and ((.size[1] - $h) | fabs) <= 1' \
      <<<"$win" >/dev/null; then
    dispatch "hl.dsp.window.resize({window=$selector, x=$3, y=$4, relative=false})"
  fi
  dispatch "hl.dsp.window.move({window=$selector, x=$1, y=$2, relative=false})"
  dispatch "hl.dsp.window.bring_to_top()"
}

# Hyprland's coordinates describe the client, excluding its server decorations.
# Query exact live insets (left top right bottom) from border-axis-resize's wininsets command,
# which handles CSD/hyprbars:no_bar windows (e.g. Brave) accurately without phantom 30px gaps.
frame_insets() {
  local raw il it ir ib decorations border=0 title=0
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

absdiff() { local v=$(( $1 - $2 )); echo $(( v < 0 ? -v : v )); }

save_state() {
  printf '%s %s %s %s %s %s %s %s %s %s %s\n' \
    "$STATE" "$RX" "$RY" "$RW" "$RH" "$RMON" "$RFLOAT" "$PX" "$PY" "$PW" "$PH" > "$state_file"
}

# id монитора -> "x y w h name" рабочей области (без панелей)
mon_geom() {
  jq -r --argjson id "$1" '.[] | select(.id == $id)
    | (if .transform % 2 == 1 then [.height, .width] else [.width, .height] end) as [$w, $h]
    | "\(.x + .reserved[0]) \(.y + .reserved[1]) \(($w / .scale | floor) - .reserved[0] - .reserved[2]) \(($h / .scale | floor) - .reserved[1] - .reserved[3]) \(.name)"' <<<"$mons"
}

# left|right -> id ближайшего монитора с той стороны (или пусто)
neighbor() {
  jq -r --argjson id "$mon" --arg d "$1" '
    (.[] | select(.id == $id)) as $c
    | [.[] | select(.id != $id) | select(if $d == "left" then .x < $c.x else .x > $c.x end)]
    | sort_by(.x) | (if $d == "left" then last else first end) | .id // empty' <<<"$mons"
}

remember() {
  RX=$WX RY=$WY RW=$WW RH=$WH RMON=$mon
  RFLOAT=$(jq -r '.floating' <<<"$win")
}

place() {  # place <состояние> [id монитора]
  local target=${2:-$mon} MX MY MW MH name x y w h border title
  read -r MX MY MW MH name < <(mon_geom "$target")
  if [[ $target != "$mon" ]]; then move_monitor "$name"; fi
  local hw=$(( MW / 2 )) hh=$(( MH / 2 ))
  case $1 in
    max) x=$MX          y=$MY          w=$MW          h=$MH ;;
    L)   x=$MX          y=$MY          w=$hw          h=$MH ;;
    R)   x=$(( MX+hw )) y=$MY          w=$(( MW-hw )) h=$MH ;;
    TL)  x=$MX          y=$MY          w=$hw          h=$hh ;;
    TR)  x=$(( MX+hw )) y=$MY          w=$(( MW-hw )) h=$hh ;;
    BL)  x=$MX          y=$(( MY+hh )) w=$hw          h=$(( MH-hh )) ;;
    BR)  x=$(( MX+hw )) y=$(( MY+hh )) w=$(( MW-hw )) h=$(( MH-hh )) ;;
  esac
  if [[ $(jq -r '.fullscreen // 0' <<<"$win") != 0 ]]; then
    dispatch "hl.dsp.window.fullscreen_state({window=$selector, internal=0, client=0, action=\"set\"})"
  fi
  dispatch "hl.dsp.window.float({window=$selector, action=\"on\"})"
  local il it ir ib
  read -r il it ir ib < <(frame_insets)
  x=$(( x + il )) y=$(( y + it ))
  w=$(( w - il - ir )) h=$(( h - it - ib ))
  (( w > 0 && h > 0 )) || return 1
  geometry "$x" "$y" "$w" "$h"
  STATE=$1 PX=$x PY=$y PW=$w PH=$h
}

# окно у края: на соседний монитор, иначе на другую сторону текущего
over_edge() { local n; n=$(neighbor "$1"); place "$2" "${n:-$mon}"; }

restore() {
  if [[ $(jq -r '.fullscreen // 0' <<<"$win") != 0 ]]; then
    dispatch "hl.dsp.window.fullscreen_state({window=$selector, internal=0, client=0, action=\"set\"})"
  fi
  if [[ $RFLOAT == false ]]; then
    dispatch "hl.dsp.window.float({window=$selector, action=\"off\"})"
  else
    local x=$RX y=$RY w=$RW h=$RH MX MY MW MH il it ir ib
    read -r MX MY MW MH _ < <(mon_geom "$mon")
    read -r il it ir ib < <(frame_insets)
    if (( w <= 0 || h <= 0 )); then
      w=$(( MW * 70 / 100 )) h=$(( (MH - it - ib) * 75 / 100 ))
      x=$(( MX + (MW - w) / 2 )) y=$(( MY + it + (MH - it - ib - h) / 2 ))
    elif [[ $RMON != "$mon" ]]; then
      x=$(( MX + (MW - w) / 2 )) y=$(( MY + it + (MH - it - ib - h) / 2 ))
    fi
    (( y < MY + it )) && y=$(( MY + it ))
    geometry "$x" "$y" "$w" "$h"
  fi
  rm -f "$state_file"; exit 0
}

minimize() {
  local workspace_id
  workspace_id=$(jq -r '.workspace.id' <<<"$win")
  [[ $workspace_id =~ ^[1-9][0-9]*$ ]] || exit 0
  if [[ $(omarchy-hyprland-workspace-layout-current "$workspace_id") == floating ]]; then
    omarchy-hyprland-window-minimize "$addr"
  else
    dispatch "hl.dsp.window.move({window=$selector, workspace=\"special:minimized\", follow=false})"
    dispatch "hl.dsp.focus({workspace=\"$workspace_id\"})"
  fi
  save_state; exit 0
}

unminimize() {
  local wsid special_open
  wsid=$(jq -r --argjson id "$mon" '.[] | select(.id == $id) | .activeWorkspace.id' <<<"$mons")
  special_open=$(jq -r --argjson id "$mon" '.[] | select(.id == $id) | .specialWorkspace.name // empty' <<<"$mons")
  [[ $wsid =~ ^[1-9][0-9]*$ ]] || exit 0
  dispatch "hl.dsp.window.move({window=$selector, workspace=\"$wsid\", follow=false})"
  if [[ $special_open == "special:minimized" ]]; then
    dispatch 'hl.dsp.workspace.toggle_special("minimized")'
  fi
  dispatch "hl.dsp.focus({window=$selector})"
  dispatch "hl.dsp.window.bring_to_top()"
  exit 0
}

if [[ $ws == special:minimized ]]; then
  [[ $cmd == up || $cmd == toggle ]] && unminimize
  exit 0
fi

# Если STATE=normal, но окно уже стоит в одной из позиций снапа (включая max),
# восстанавливаем соответствующий STATE по геометрии.
detect_snap() {
  [[ $(jq -r '.floating' <<<"$win") == true ]] || return 0
  local MX MY MW MH _ il it ir ib hw hh s gx gy gw gh
  read -r MX MY MW MH _ < <(mon_geom "$mon")
  read -r il it ir ib < <(frame_insets)
  hw=$(( MW / 2 )) hh=$(( MH / 2 ))
  for s in max TL TR BL BR L R; do
    case $s in
      max) gx=$MX          gy=$MY          gw=$MW          gh=$MH ;;
      L)   gx=$MX          gy=$MY          gw=$hw          gh=$MH ;;
      R)   gx=$(( MX+hw )) gy=$MY          gw=$(( MW-hw )) gh=$MH ;;
      TL)  gx=$MX          gy=$MY          gw=$hw          gh=$hh ;;
      TR)  gx=$(( MX+hw )) gy=$MY          gw=$(( MW-hw )) gh=$hh ;;
      BL)  gx=$MX          gy=$(( MY+hh )) gw=$hw          gh=$(( MH-hh )) ;;
      BR)  gx=$(( MX+hw )) gy=$(( MY+hh )) gw=$(( MW-hw )) gh=$(( MH-hh )) ;;
    esac
    gx=$(( gx + il )) gy=$(( gy + it ))
    gw=$(( gw - il - ir )) gh=$(( gh - it - ib ))
    if (( $(absdiff "$WX" "$gx") <= TOL && $(absdiff "$WY" "$gy") <= TOL &&
          $(absdiff "$WW" "$gw") <= TOL && $(absdiff "$WH" "$gh") <= TOL )); then
      STATE=$s PX=$gx PY=$gy PW=$gw PH=$gh
      return 0
    fi
  done
}

FS=$(jq -r '.fullscreen // 0' <<<"$win")
if [[ $FS == 1 ]]; then
  STATE=max
elif [[ $STATE != normal ]] && (( $(absdiff "$WX" "$PX") > TOL || $(absdiff "$WY" "$PY") > TOL ||
                                  $(absdiff "$WW" "$PW") > TOL || $(absdiff "$WH" "$PH") > TOL )); then
  STATE=normal
fi

if [[ $STATE == normal && $FS == 0 ]]; then
  detect_snap
fi

case "$STATE:$cmd" in
  normal:left)   remember; place L ;;
  normal:right)  remember; place R ;;
  normal:up)     remember; place max ;;
  normal:toggle) remember; place max ;;
  normal:down)   minimize ;;

  max:left)   place L ;;
  max:right)  place R ;;
  max:down)   restore ;;
  max:toggle) restore ;;

  L:left)           over_edge left R ;;
  R:right)          over_edge right L ;;
  L:right)          place R ;;
  R:left)           place L ;;
  L:up)   place TL ;;
  L:down) place BL ;;
  R:up)   place TR ;;
  R:down) place BR ;;

  TL:up|TR:up)     place max ;;
  TL:down)         place L ;;
  TR:down)         place R ;;
  BL:up)           place L ;;
  BR:up)           place R ;;
  BL:down|BR:down) minimize ;;

  TL:left)  over_edge left TR ;;
  TL:right) place TR ;;
  TR:right) over_edge right TL ;;
  TR:left)  place TL ;;
  BL:left)  over_edge left BR ;;
  BL:right) place BR ;;
  BR:right) over_edge right BL ;;
  BR:left)  place BL ;;

  *:toggle) place max ;;

  *:monleft|*:monright)
    n=$(neighbor "${cmd#mon}")
    [[ -n $n ]] || exit 0
    if [[ $STATE == normal ]]; then
      read -r _ _ _ _ name < <(mon_geom "$n")
      move_monitor "$name"
      exit 0
    fi
    place "$STATE" "$n" ;;

  *) exit 0 ;;
esac
save_state
