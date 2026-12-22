#!/usr/bin/env bash
set -euo pipefail

HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
SO_PATH="$HYPR_DIR/plugins/border-axis-resize/border-axis-resize.so"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m  %s\n' "$*"; }

if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1; then
  info "Unloading border-axis-resize plugin"
  hyprctl plugin unload "$SO_PATH" >/dev/null 2>&1 || true
fi

if [[ -f "$HYPR_DIR/hyprland.lua" ]] && command -v python3 >/dev/null 2>&1; then
  info "Removing omarchy-windows-hypr hooks from $HYPR_DIR/hyprland.lua"
  python3 - "$HYPR_DIR/hyprland.lua" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

text = re.sub(
    r"\n?-- >>> omarchy-windows-hypr defaults >>>.*?-- <<< omarchy-windows-hypr defaults <<<\n?",
    "\n",
    text,
    flags=re.S,
)
text = re.sub(
    r"-- >>> omarchy-windows-hypr toggles >>>.*?-- <<< omarchy-windows-hypr toggles <<<",
    'require("default.hypr.toggles")',
    text,
    flags=re.S,
)

path.write_text(text, encoding="utf-8")
PY
fi

info "Removing installed modules, scripts, and plugin files"
rm -f "$HYPR_DIR/winmode.lua" "$HYPR_DIR/winmode-bindings.lua" "$HYPR_DIR/scripts/winsnap.sh" "$HYPR_DIR/scripts/winpop.sh"
rm -rf "$HYPR_DIR/plugins/border-axis-resize"

if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] && command -v hyprctl >/dev/null 2>&1; then
  hyprctl reload >/dev/null
fi

ok "Uninstalled omarchy-windows-hypr."
printf '    To switch Omarchy back to tiling mode, run: omarchy hyprland workspace layout default dwindle\n'
