#!/usr/bin/env bash
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HYPR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m  %s\n' "$*"; }
err()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

for cmd in hyprctl jq g++ pkg-config python3; do
  command -v "$cmd" >/dev/null 2>&1 || err "Missing required command '$cmd'. Install it first (e.g. sudo pacman -S --needed base-devel pkgconf jq python)."
done

[[ -d "$HYPR_DIR" && -f "$HYPR_DIR/hyprland.lua" ]] || err "Could not find Omarchy Lua config at $HYPR_DIR/hyprland.lua."

BACKUP_DIR="${HYPR_DIR}.backup-$(date +%Y%m%d-%H%M%S)"
info "Backing up existing Hyprland config to $BACKUP_DIR"
cp -a "$HYPR_DIR" "$BACKUP_DIR"

info "Installing Windows/KDE mode modules and scripts into $HYPR_DIR"
install -Dm644 "$REPO_DIR/config/hypr/winmode.lua"          "$HYPR_DIR/winmode.lua"
install -Dm644 "$REPO_DIR/config/hypr/winmode-bindings.lua" "$HYPR_DIR/winmode-bindings.lua"
install -Dm755 "$REPO_DIR/scripts/winsnap.sh"               "$HYPR_DIR/scripts/winsnap.sh"
install -Dm755 "$REPO_DIR/scripts/winpop.sh"                "$HYPR_DIR/scripts/winpop.sh"
install -Dm644 "$REPO_DIR/plugins/border-axis-resize/main.cpp"  "$HYPR_DIR/plugins/border-axis-resize/main.cpp"
install -Dm755 "$REPO_DIR/plugins/border-axis-resize/build.sh"  "$HYPR_DIR/plugins/border-axis-resize/build.sh"
install -Dm755 "$REPO_DIR/plugins/border-axis-resize/ensure.sh" "$HYPR_DIR/plugins/border-axis-resize/ensure.sh"

info "Wiring winmode hooks into $HYPR_DIR/hyprland.lua (preserving your personal input/monitors/bindings)"
python3 - "$HYPR_DIR/hyprland.lua" <<'PY'
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

# Strip any previous installation blocks first (idempotent reinstall).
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

defaults_block = (
    'require("default.hypr.omarchy")\n'
    '-- >>> omarchy-windows-hypr defaults >>>\n'
    'require("hypr.winmode").defaults()\n'
    '-- <<< omarchy-windows-hypr defaults <<<'
)
if 'require("default.hypr.omarchy")' not in text:
    raise SystemExit('Could not find require("default.hypr.omarchy") in hyprland.lua')
text = text.replace('require("default.hypr.omarchy")', defaults_block, 1)

toggles_block = (
    '-- >>> omarchy-windows-hypr toggles >>>\n'
    'require("hypr.winmode").pre_toggles()\n'
    'require("default.hypr.toggles")\n'
    'require("hypr.winmode").post_toggles()\n'
    '-- <<< omarchy-windows-hypr toggles <<<'
)
if 'require("default.hypr.toggles")' not in text:
    raise SystemExit('Could not find require("default.hypr.toggles") in hyprland.lua')
text = text.replace('require("default.hypr.toggles")', toggles_block, 1)

path.write_text(text, encoding="utf-8")
PY

if command -v luac >/dev/null 2>&1; then
  luac -p "$HYPR_DIR/hyprland.lua" "$HYPR_DIR/winmode.lua" "$HYPR_DIR/winmode-bindings.lua"
fi

info "Building native border-axis-resize & Aero/KDE snap plugin"
"$HYPR_DIR/plugins/border-axis-resize/build.sh"

if command -v omarchy >/dev/null 2>&1; then
  info "Setting default workspace layout to floating (enables window titlebars)"
  omarchy hyprland workspace layout default floating || true
fi

if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  SO_PATH="$HYPR_DIR/plugins/border-axis-resize/border-axis-resize.so"
  hyprctl plugin unload "$SO_PATH" >/dev/null 2>&1 || true
  hyprctl plugin load "$SO_PATH" >/dev/null
  hyprctl reload >/dev/null
fi

ok "Installation complete! Backup saved at: $BACKUP_DIR"
