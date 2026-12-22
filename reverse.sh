#!/bin/sh

set -eu

PREFIX="${DESKTOPMOD_PREFIX:-/usr/local/desktopmod}"
DESKTOP="${DESKTOPMOD_DESKTOP:-}"
TEST_MODE=0

usage() {
  cat <<'EOF'
Usage: sh ./reverse.sh [--prefix PATH] [--desktop PATH] [--test] [--yes]

  --prefix PATH  Prefix to remove (default /usr/local/desktopmod)
  --desktop PATH Desktop directory (default /home/chronos/user/MyFiles/Desktop)
  --test         Remove only /tmp/chosdm-test
  --yes          Confirm removal
EOF
}

YES=0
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
  PREFIX=/tmp/chosdm-test/prefix
  DESKTOP=/tmp/chosdm-test/Desktop
fi

if [ -z "$DESKTOP" ]; then
  DESKTOP="/home/chronos/user/MyFiles/Desktop"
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

if [ -x "$PREFIX/bin/desktopmod" ]; then
  DESKTOPMOD_PREFIX="$PREFIX" DESKTOPMOD_DESKTOP="$DESKTOP" \
    "$PREFIX/bin/desktopmod" uninstall --yes >/dev/null 2>&1 || true
fi

if [ -d "$PREFIX" ]; then
  find "$PREFIX" -depth -delete 2>/dev/null || rm -rf "$PREFIX"
fi

if [ -f "$DESKTOP/Terminal.url" ]; then
  rm -f "$DESKTOP/Terminal.url"
fi

if [ "$TEST_MODE" -eq 1 ] && [ -d "$DESKTOP" ]; then
  find "$DESKTOP" -depth -delete 2>/dev/null || rm -rf "$DESKTOP"
fi

printf 'CHOSDM reversed for prefix=%s desktop=%s\n' "$PREFIX" "$DESKTOP"
