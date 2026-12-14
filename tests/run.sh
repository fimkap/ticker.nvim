#!/bin/sh
# Run the headless tests with throwaway data and cache folders, so your keys and cache are never touched.
set -e
dir=$(mktemp -d "${TMPDIR:-/tmp}/ticker-test.XXXXXX")
trap 'rm -rf "$dir"' EXIT
cd "$(dirname "$0")/.."
VOLT="${VOLT:-$HOME/.local/share/nvim/lazy/volt}" BASE46_CACHE="${BASE46_CACHE:-$HOME/.local/share/nvim/base46/}" \
  XDG_DATA_HOME="$dir/data" XDG_CACHE_HOME="$dir/cache" XDG_STATE_HOME="$dir/state" \
  nvim --headless --clean -c "luafile tests/run.lua" -c "cq!"

# mouse and keyboard, with Neovim's event loop running
VOLT="${VOLT:-$HOME/.local/share/nvim/lazy/volt}" BASE46_CACHE="${BASE46_CACHE:-$HOME/.local/share/nvim/base46/}" \
  XDG_DATA_HOME="$dir/data" XDG_CACHE_HOME="$dir/cache" XDG_STATE_HOME="$dir/state" TICKER_MOUSE_OUT="$dir/mouse.txt" \
  nvim --headless --clean -c "luafile tests/mouse.lua" || status=$?
cat "$dir/mouse.txt"
exit "${status:-0}"
