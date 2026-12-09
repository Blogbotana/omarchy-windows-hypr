#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="border-axis-resize.so.tmp.$$"
g++ -shared -fPIC --no-gnu-unique -O2 -std=c++23 \
  $(pkg-config --cflags hyprland) \
  main.cpp -o "$tmp"
mv -f "$tmp" border-axis-resize.so
