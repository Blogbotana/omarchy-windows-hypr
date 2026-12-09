#!/usr/bin/env bash
set -euo pipefail
dir="$(cd "$(dirname "$0")" && pwd)"
so="$dir/border-axis-resize.so"

if [[ ! -f $so || /usr/bin/Hyprland -nt $so ]] || ! hyprctl plugins list | grep -q "border-axis-resize"; then
  "$dir/build.sh"
  hyprctl plugin load "$so" >/dev/null
fi
