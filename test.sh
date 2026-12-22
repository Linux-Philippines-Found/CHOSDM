#!/bin/sh

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
TEST_ROOT=$(mktemp -d /tmp/chosdm-test.XXXXXX)
PREFIX="$TEST_ROOT/prefix"
DESKTOP="$TEST_ROOT/Desktop"
ORIGINAL_MANIFEST="$TEST_ROOT/original-manifest.json"
ORIGINAL_STUB="$TEST_ROOT/original-terminal.url"

pass=0
fail=0
reversed=0

cleanup() {
  if [ "$reversed" -eq 0 ] && [ -f "$PREFIX/.rollback/chosdm-owned" ]; then
    sh "$ROOT/reverse.sh" --prefix "$PREFIX" --desktop "$DESKTOP" --yes >/dev/null 2>&1 || :
  fi
  rm -f "$PREFIX/keep-user-data" "$PREFIX/etc/folders.json" \
    "$PREFIX/logs/launcher.log" "$DESKTOP/Terminal.url" \
    "$ORIGINAL_MANIFEST" "$ORIGINAL_STUB"
  rmdir "$PREFIX/bin" "$PREFIX/etc" "$PREFIX/logs" "$PREFIX" "$DESKTOP" "$TEST_ROOT" 2>/dev/null || :
}
trap cleanup EXIT HUP INT TERM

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

check "shell syntax" sh -n "$ROOT/install.sh" "$ROOT/reverse.sh" "$ROOT/test.sh" \
  "$ROOT/desktopmod/bin/desktopmod" \
  "$ROOT/desktopmod/bin/desktopmod-open" \
  "$ROOT/desktopmod/bin/desktopmod-watch"

if [ -f "$ROOT/package.json" ] && command -v npm >/dev/null 2>&1; then
  if [ ! -d "$ROOT/node_modules" ]; then
    (cd "$ROOT" && npm ci --ignore-scripts >/dev/null 2>&1) || true
  fi
  check "TypeScript tests" sh -c 'cd "$1" && npm test' sh "$ROOT"
  check "TypeScript type-check" sh -c 'cd "$1" && npm run typecheck' sh "$ROOT"
  check "browser bundle" sh -c 'cd "$1" && npm run build:web' sh "$ROOT"
fi

mkdir -p "$PREFIX/bin" "$PREFIX/etc" "$PREFIX/logs" "$DESKTOP"
cat >"$PREFIX/etc/folders.json" <<'EOF'
{"folders":{"Desktop":["Terminal.url"],"Tools":["Terminal"]},"pinned":[{"id":"terminal","label":"Terminal","category":"Tools","target":"chrome://terminal"}]}
EOF
printf 'pre-install desktop stub\n' >"$DESKTOP/Terminal.url"
printf 'preserve this user file\n' >"$PREFIX/keep-user-data"
cp "$PREFIX/etc/folders.json" "$ORIGINAL_MANIFEST"
cp "$DESKTOP/Terminal.url" "$ORIGINAL_STUB"

check "test install" sh -c 'cd "$1" && sh ./install.sh --prefix "$2" --desktop "$3"' sh "$ROOT" "$PREFIX" "$DESKTOP"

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
  DESKTOPMOD_PREFIX="$PREFIX" sh "$PREFIX/bin/desktopmod-watch" &
  watcher=$!
  sleep 1
  printf "terminal\n" >>"$PREFIX/logs/launch.queue"
  sleep 2
  kill "$watcher" 2>/dev/null || true
  wait "$watcher" 2>/dev/null || true
  grep -q "open id=terminal target=chrome://terminal" "$PREFIX/logs/launcher.log"
' sh "$PREFIX"

check "desktopmod check" sh -c '
  DESKTOPMOD_PREFIX="$1" DESKTOPMOD_DESKTOP="$2" "$1/bin/desktopmod" check
' sh "$PREFIX" "$DESKTOP"

check "reverse install" sh -c 'cd "$1" && sh ./reverse.sh --prefix "$2" --desktop "$3" --yes' sh "$ROOT" "$PREFIX" "$DESKTOP"
reversed=1

check "reverse restores manifest" cmp -s "$ORIGINAL_MANIFEST" "$PREFIX/etc/folders.json"
check "reverse restores desktop stub" cmp -s "$ORIGINAL_STUB" "$DESKTOP/Terminal.url"
check "reverse preserves unrelated prefix data" test -f "$PREFIX/keep-user-data"
check "reverse leaves no rollback data" test ! -e "$PREFIX/.rollback"
check "reverse preserves pre-existing empty directories" test -d "$PREFIX/bin"

printf '\nResult: %d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
