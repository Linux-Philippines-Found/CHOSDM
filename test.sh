#!/bin/sh

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PREFIX=/tmp/chosdm-test/prefix
DESKTOP=/tmp/chosdm-test/Desktop

pass=0
fail=0

check() {
  name=$1
  shift
  if "$@"; then
    printf 'PASS %s\n' "$name"
    pass=$((pass + 1))
  else
    printf 'FAIL %s\n' "$name" >&2
    fail=$((fail + 1))
  fi
}

printf 'CHOSDM test harness\n'

check "shell syntax" sh -n "$ROOT/install.sh" "$ROOT/reverse.sh" \
  "$ROOT/desktopmod/bin/desktopmod" \
  "$ROOT/desktopmod/bin/desktopmod-open" \
  "$ROOT/desktopmod/bin/desktopmod-watch"

if [ -f "$ROOT/package.json" ] && command -v npm >/dev/null 2>&1; then
  if [ ! -d "$ROOT/node_modules" ]; then
    (cd "$ROOT" && npm ci --ignore-scripts >/dev/null 2>&1) || true
  fi
  check "TypeScript tests" sh -c 'cd "$1" && npm test' sh "$ROOT"
  check "TypeScript type-check" sh -c 'cd "$1" && npm run typecheck' sh "$ROOT"
fi

check "test install" sh -c 'cd "$1" && sh ./install.sh --test' sh "$ROOT"

check "desktop stub" test -f "$DESKTOP/Terminal.url"
check "manifest exists" test -f "$PREFIX/etc/folders.json"
check "queue exists" test -f "$PREFIX/logs/launch.queue"

check "launcher target" sh -c '
  PREFIX=$1; DESKTOP=$2
  DESKTOPMOD_LAUNCH_CMD='\''printf "launch:%s\n" "$1"'\''
  export DESKTOPMOD_LAUNCH_CMD
  DESKTOPMOD_PREFIX="$PREFIX" DESKTOPMOD_DESKTOP="$DESKTOP" \
    "$PREFIX/bin/desktopmod-open" terminal |
  grep -q "^launch:chrome://terminal$"
' sh "$PREFIX" "$DESKTOP"

check "launcher log" grep -q 'open id=terminal target=chrome://terminal' "$PREFIX/logs/launcher.log"

check "queue watch smoke" sh -c '
  PREFIX=$1
  printf "terminal\n" >>"$PREFIX/logs/launch.queue"
  DESKTOPMOD_PREFIX="$PREFIX" sh "$PREFIX/bin/desktopmod-watch" &
  watcher=$!
  sleep 2
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" 2>/dev/null || true
  grep -q "open id=terminal target=chrome://terminal" "$PREFIX/logs/launcher.log"
' sh "$PREFIX"

check "desktopmod check" sh -c '
  DESKTOPMOD_PREFIX="$1" DESKTOPMOD_DESKTOP="$2" "$1/bin/desktopmod" check
' sh "$PREFIX" "$DESKTOP"

check "reverse test install" sh -c 'cd "$1" && sh ./reverse.sh --test --yes' sh "$ROOT"

check "reverse removes prefix" test ! -e "$PREFIX"
check "reverse removes desktop" test ! -e "$DESKTOP"

printf '\nResult: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
