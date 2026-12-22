#!/bin/sh

set -eu

PREFIX="${DESKTOPMOD_PREFIX:-/usr/local/desktopmod}"
DESKTOP="${DESKTOPMOD_DESKTOP:-}"
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DRY_RUN=0
TEST_MODE=0

usage() {
  cat <<'EOF'
Usage: sh ./install.sh [--prefix PATH] [--desktop PATH] [--test] [--dry-run]

  --prefix PATH  Install beneath PATH (default /usr/local/desktopmod)
  --desktop PATH Desktop directory (default /home/chronos/user/MyFiles/Desktop)
  --test         Use a temporary isolated prefix and desktop under /tmp
  --dry-run      Print actions without changing files
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --prefix)
      [ "$#" -ge 2 ] || { printf 'Missing value for --prefix\n' >&2; exit 2; }
      PREFIX=$2; shift 2 ;;
    --desktop)
      [ "$#" -ge 2 ] || { printf 'Missing value for --desktop\n' >&2; exit 2; }
      DESKTOP=$2; shift 2 ;;
    --test)
      TEST_MODE=1; shift ;;
    --dry-run)
      DRY_RUN=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      printf 'Unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2 ;;
  esac
done

if [ "$TEST_MODE" -eq 1 ]; then
  PREFIX="${PREFIX:-/tmp/chosdm-test/prefix}"
  DESKTOP="${DESKTOP:-/tmp/chosdm-test/Desktop}"
  case "$PREFIX" in
    /tmp/chosdm-test/*) ;;
    *) PREFIX=/tmp/chosdm-test/prefix ;;
  esac
  case "$DESKTOP" in
    /tmp/chosdm-test/*) ;;
    *) DESKTOP=/tmp/chosdm-test/Desktop ;;
  esac
fi

if [ -z "$DESKTOP" ]; then
  if [ -d "/home/chronos/user/MyFiles/Desktop" ]; then
    DESKTOP="/home/chronos/user/MyFiles/Desktop"
  elif [ -n "${HOME:-}" ]; then
    DESKTOP="$HOME/Desktop"
  else
    DESKTOP="/tmp/chosdm-test/Desktop"
  fi
fi

if [ "$DRY_RUN" -eq 1 ]; then
  printf 'Would install prefix: %s\n' "$PREFIX"
  printf 'Would generate desktop: %s\n' "$DESKTOP"
  exit 0
fi

if [ -e "$PREFIX" ] && [ ! -d "$PREFIX" ]; then
  printf 'Install prefix is not a directory: %s\n' "$PREFIX" >&2
  exit 1
fi

if [ -e "$DESKTOP" ] && [ ! -d "$DESKTOP" ]; then
  printf 'Desktop path is not a directory: %s\n' "$DESKTOP" >&2
  exit 1
fi

mkdir -p "$PREFIX/bin" "$PREFIX/etc" "$PREFIX/logs"

if [ "$TEST_MODE" -eq 1 ] && [ -d "$PREFIX" ]; then
  rm -rf "$PREFIX"
  mkdir -p "$PREFIX/bin" "$PREFIX/etc" "$PREFIX/logs"
fi

mkdir -p "$DESKTOP"

install -m 0755 "$SCRIPT_DIR/desktopmod/bin/desktopmod" "$PREFIX/bin/desktopmod"
install -m 0755 "$SCRIPT_DIR/desktopmod/bin/desktopmod-open" "$PREFIX/bin/desktopmod-open"
install -m 0755 "$SCRIPT_DIR/desktopmod/bin/desktopmod-watch" "$PREFIX/bin/desktopmod-watch"

if [ ! -e "$PREFIX/etc/folders.json" ]; then
  install -m 0644 "$SCRIPT_DIR/desktopmod/etc/folders.json" "$PREFIX/etc/folders.json"
fi

touch "$PREFIX/logs/launch.queue" "$PREFIX/logs/launcher.log"

cat >"$PREFIX/logs/chosdm-files.txt" <<EOF
$PREFIX/bin/desktopmod
$PREFIX/bin/desktopmod-open
$PREFIX/bin/desktopmod-watch
$PREFIX/etc/folders.json
$PREFIX/logs/launch.queue
$PREFIX/logs/launcher.log
$PREFIX/logs/chosdm-files.txt
EOF

DESKTOPMOD_PREFIX="$PREFIX" DESKTOPMOD_DESKTOP="$DESKTOP" \
  "$PREFIX/bin/desktopmod" sync
DESKTOPMOD_PREFIX="$PREFIX" DESKTOPMOD_DESKTOP="$DESKTOP" \
  "$PREFIX/bin/desktopmod" check

printf 'CHOSDM installed at %s\n' "$PREFIX"
printf 'Desktop: %s\n' "$DESKTOP"
