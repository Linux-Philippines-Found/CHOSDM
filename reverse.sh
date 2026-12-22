#!/bin/sh

set -eu

PREFIX="${DESKTOPMOD_PREFIX:-/usr/local/desktopmod}"
DESKTOP="${DESKTOPMOD_DESKTOP:-}"
DESKTOP_SET=0
[ -n "$DESKTOP" ] && DESKTOP_SET=1
TEST_MODE=0
YES=0

usage() {
  cat <<'EOF'
Usage: sh ./reverse.sh [--prefix PATH] [--desktop PATH] [--test] --yes

  --prefix PATH  Prefix to restore (default /usr/local/desktopmod)
  --desktop PATH Desktop directory used during installation
  --test         Reverse only the isolated /tmp/chosdm-test-* paths
  --yes          Confirm restoration
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --prefix)
      [ "$#" -ge 2 ] || { printf 'Missing value for --prefix\n' >&2; exit 2; }
      PREFIX=$2; shift 2 ;;
    --desktop)
      [ "$#" -ge 2 ] || { printf 'Missing value for --desktop\n' >&2; exit 2; }
      DESKTOP=$2; DESKTOP_SET=1; shift 2 ;;
    --test)
      TEST_MODE=1; shift ;;
    --yes)
      YES=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      printf 'Unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2 ;;
  esac
done

if [ "$TEST_MODE" -eq 1 ]; then
  PREFIX=/tmp/chosdm-test-prefix
  DESKTOP=/tmp/chosdm-test-desktop
  DESKTOP_SET=1
fi

if [ "$YES" -ne 1 ]; then
  printf 'Refusing to reverse CHOSDM without --yes\n' >&2
  exit 2
fi

case "$PREFIX" in
  /|/tmp|/home|/usr|/usr/local|/home/chronos|/home/chronos/user|/home/chronos/user/MyFiles)
    printf 'Refusing unsafe reverse target: %s\n' "$PREFIX" >&2
    exit 1 ;;
esac
if [ -L "$PREFIX" ] || [ -L "$PREFIX/.rollback" ]; then
  printf 'Refusing symlink reverse target: %s\n' "$PREFIX" >&2
  exit 1
fi

BACKUP="$PREFIX/.rollback"
if [ ! -f "$BACKUP/chosdm-owned" ] || [ ! -f "$BACKUP/desktop-path" ]; then
  printf 'No valid CHOSDM rollback data found at %s; nothing was removed\n' "$BACKUP" >&2
  exit 1
fi

SAVED_DESKTOP=$(cat "$BACKUP/desktop-path")
if [ "$DESKTOP_SET" -eq 1 ] && [ "$DESKTOP" != "$SAVED_DESKTOP" ]; then
  printf 'Desktop path does not match rollback record: %s\n' "$SAVED_DESKTOP" >&2
  exit 1
fi

if [ -x "$PREFIX/bin/desktopmod" ]; then
  DESKTOPMOD_PREFIX="$PREFIX" DESKTOPMOD_DESKTOP="$SAVED_DESKTOP" \
    "$PREFIX/bin/desktopmod" uninstall --yes
  exit 0
fi

restore_file() {
  key=$1
  target=$2
  if [ ! -f "$BACKUP/recorded/$key" ]; then
    printf 'Missing rollback record for %s\n' "$target" >&2
    return 1
  fi
  if [ -f "$BACKUP/original/$key" ]; then
    mkdir -p "$(dirname "$target")"
    tmp=$(mktemp "$(dirname "$target")/.desktopmod-restore.XXXXXX")
    cp -p "$BACKUP/original/$key" "$tmp"
    mv -f "$tmp" "$target"
  elif [ -f "$BACKUP/absent/$key" ]; then
    rm -f "$target"
  else
    printf 'Invalid rollback record for %s\n' "$target" >&2
    return 1
  fi
}

restore_file desktop/Terminal.url "$SAVED_DESKTOP/Terminal.url"
restore_file logs/sync.lock "$PREFIX/logs/sync.lock"
restore_file logs/chosdm-files.txt "$PREFIX/logs/chosdm-files.txt"
restore_file logs/launcher.log "$PREFIX/logs/launcher.log"
restore_file logs/launch.queue "$PREFIX/logs/launch.queue"
restore_file etc/folders.json "$PREFIX/etc/folders.json"
restore_file bin/desktopmod-icon "$PREFIX/bin/desktopmod-icon"
restore_file bin/desktopmod-watch "$PREFIX/bin/desktopmod-watch"
restore_file bin/desktopmod-open "$PREFIX/bin/desktopmod-open"
restore_file bin/desktopmod "$PREFIX/bin/desktopmod"

PREFIX_CREATED=0
[ -f "$BACKUP/directories-created/prefix" ] && PREFIX_CREATED=1
[ -f "$BACKUP/directories-created/desktop" ] && rmdir "$SAVED_DESKTOP" 2>/dev/null || :
[ -f "$BACKUP/directories-created/bin" ] && rmdir "$PREFIX/bin" 2>/dev/null || :
[ -f "$BACKUP/directories-created/etc" ] && rmdir "$PREFIX/etc" 2>/dev/null || :
[ -f "$BACKUP/directories-created/logs" ] && rmdir "$PREFIX/logs" 2>/dev/null || :
rm -rf "$BACKUP"
[ "$PREFIX_CREATED" -eq 1 ] && rmdir "$PREFIX" 2>/dev/null || :
printf 'CHOSDM reversed; pre-install files restored\n'
