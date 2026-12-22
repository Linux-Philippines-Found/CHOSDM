#!/bin/sh

set -eu

PREFIX="${DESKTOPMOD_PREFIX:-/usr/local/desktopmod}"
DESKTOP="${DESKTOPMOD_DESKTOP:-}"
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DRY_RUN=0
TEST_MODE=0
PREFIX_SET=0
[ -n "${DESKTOPMOD_PREFIX:-}" ] && PREFIX_SET=1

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
      PREFIX=$2; PREFIX_SET=1; shift 2 ;;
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
  if [ "$PREFIX_SET" -eq 0 ]; then
    PREFIX=/tmp/chosdm-test-prefix
  fi
  DESKTOP="${DESKTOP:-/tmp/chosdm-test-desktop}"
  case "$PREFIX" in
    /tmp/chosdm-test-prefix|/tmp/chosdm-test/*) ;;
    *) printf '%s\n' '--test prefix must be under /tmp/chosdm-test' >&2; exit 2 ;;
  esac
  case "$DESKTOP" in
    /tmp/chosdm-test-desktop|/tmp/chosdm-test/*) ;;
    *) DESKTOP=/tmp/chosdm-test-desktop ;;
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
if [ -L "$PREFIX" ]; then
  printf 'Refusing symlink install prefix: %s\n' "$PREFIX" >&2
  exit 1
fi

if [ -e "$DESKTOP" ] && [ ! -d "$DESKTOP" ]; then
  printf 'Desktop path is not a directory: %s\n' "$DESKTOP" >&2
  exit 1
fi
if [ -L "$DESKTOP" ]; then
  printf 'Refusing symlink desktop path: %s\n' "$DESKTOP" >&2
  exit 1
fi
if [ ! -d "$(dirname "$PREFIX")" ] || [ ! -d "$(dirname "$DESKTOP")" ]; then
  printf 'Install and desktop parent directories must already exist\n' >&2
  exit 1
fi

for required in jq install cp mktemp chmod; do
  if ! command -v "$required" >/dev/null 2>&1; then
    printf 'Missing required command: %s\n' "$required" >&2
    exit 1
  fi
done

if [ "$TEST_MODE" -eq 1 ] && [ -e "$PREFIX" ]; then
  printf 'Test prefix already exists; reverse it first: %s\n' "$PREFIX" >&2
  exit 1
fi

BACKUP="$PREFIX/.rollback"
if [ -L "$BACKUP" ]; then
  printf 'Refusing symlink rollback path: %s\n' "$BACKUP" >&2
  exit 1
fi
if [ -e "$BACKUP" ] && [ ! -f "$BACKUP/chosdm-owned" ]; then
  printf 'Refusing to overwrite existing rollback data: %s\n' "$BACKUP" >&2
  exit 1
fi

if [ -d "$PREFIX" ]; then
  PREFIX_PREEXISTED=1
else
  PREFIX_PREEXISTED=0
fi
mkdir -p "$BACKUP"
touch "$BACKUP/chosdm-owned"
mkdir -p "$BACKUP/directories-existing" "$BACKUP/directories-created"

record_directory() {
  key=$1
  target=$2
  existing="$BACKUP/directories-existing/$key"
  created="$BACKUP/directories-created/$key"
  if [ -e "$existing" ] || [ -e "$created" ]; then
    return 0
  fi
  mkdir -p "$(dirname "$existing")" "$(dirname "$created")"
  if [ -L "$target" ]; then
    printf 'Refusing symlink directory: %s\n' "$target" >&2
    return 1
  elif [ -d "$target" ]; then
    : >"$existing"
  elif [ -e "$target" ]; then
    printf 'Expected a directory at: %s\n' "$target" >&2
    return 1
  else
    : >"$created"
  fi
}

if [ "$PREFIX_PREEXISTED" -eq 1 ]; then
  : >"$BACKUP/directories-existing/prefix"
else
  : >"$BACKUP/directories-created/prefix"
fi
record_directory bin "$PREFIX/bin"
record_directory etc "$PREFIX/etc"
record_directory logs "$PREFIX/logs"
record_directory desktop "$DESKTOP"

backup_file() {
  key=$1
  target=$2
  recorded="$BACKUP/recorded/$key"
  original="$BACKUP/original/$key"
  absent="$BACKUP/absent/$key"
  [ -e "$recorded" ] && return 0

  mkdir -p "$(dirname "$recorded")" "$(dirname "$original")" "$(dirname "$absent")"
  if [ -L "$target" ]; then
    printf 'Refusing to replace symlink: %s\n' "$target" >&2
    return 1
  elif [ -f "$target" ]; then
    cp -p "$target" "$original"
  elif [ -e "$target" ]; then
    printf 'Refusing to replace non-file path: %s\n' "$target" >&2
    return 1
  else
    : >"$absent"
  fi
  : >"$recorded"
}

if [ -f "$BACKUP/desktop-path" ]; then
  old_desktop=$(cat "$BACKUP/desktop-path")
  if [ "$old_desktop" != "$DESKTOP" ]; then
    printf 'Installed desktop path differs from saved rollback path (%s)\n' "$old_desktop" >&2
    exit 1
  fi
else
  printf '%s\n' "$DESKTOP" >"$BACKUP/desktop-path"
fi

backup_file bin/desktopmod "$PREFIX/bin/desktopmod"
backup_file bin/desktopmod-open "$PREFIX/bin/desktopmod-open"
backup_file bin/desktopmod-watch "$PREFIX/bin/desktopmod-watch"
backup_file bin/desktopmod-icon "$PREFIX/bin/desktopmod-icon"
backup_file etc/folders.json "$PREFIX/etc/folders.json"
backup_file logs/launch.queue "$PREFIX/logs/launch.queue"
backup_file logs/launcher.log "$PREFIX/logs/launcher.log"
backup_file logs/chosdm-files.txt "$PREFIX/logs/chosdm-files.txt"
backup_file logs/sync.lock "$PREFIX/logs/sync.lock"
backup_file desktop/Terminal.url "$DESKTOP/Terminal.url"

rollback_on_error() {
  result=$?
  trap - EXIT HUP INT TERM
  if [ "$result" -ne 0 ]; then
    printf 'Install failed; attempting rollback\n' >&2
    sh "$SCRIPT_DIR/reverse.sh" --prefix "$PREFIX" --desktop "$DESKTOP" --yes || \
      printf 'Rollback failed; preserve recovery data at %s\n' "$BACKUP" >&2
  fi
  exit "$result"
}
trap rollback_on_error EXIT HUP INT TERM

mkdir -p "$PREFIX/bin" "$PREFIX/etc" "$PREFIX/logs" "$DESKTOP"

install -m 0755 "$SCRIPT_DIR/desktopmod/bin/desktopmod" "$PREFIX/bin/desktopmod"
install -m 0755 "$SCRIPT_DIR/desktopmod/bin/desktopmod-open" "$PREFIX/bin/desktopmod-open"
install -m 0755 "$SCRIPT_DIR/desktopmod/bin/desktopmod-watch" "$PREFIX/bin/desktopmod-watch"

if [ ! -e "$PREFIX/etc/folders.json" ]; then
  install -m 0644 "$SCRIPT_DIR/desktopmod/etc/folders.json" "$PREFIX/etc/folders.json"
fi

touch "$PREFIX/logs/launch.queue" "$PREFIX/logs/launcher.log"
if command -v id >/dev/null 2>&1 &&
  command -v chgrp >/dev/null 2>&1 &&
  chronos_group=$(id -gn chronos 2>/dev/null); then
  chgrp "$chronos_group" "$PREFIX/logs/launch.queue" "$PREFIX/logs/launcher.log"
  chmod 0660 "$PREFIX/logs/launch.queue" "$PREFIX/logs/launcher.log"
else
  chmod 0600 "$PREFIX/logs/launch.queue" "$PREFIX/logs/launcher.log"
  printf 'Warning: could not find the chronos group; queue files are writable only by the installing user.\n' >&2
fi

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
trap - EXIT HUP INT TERM
