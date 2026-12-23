#!/bin/sh

set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)

printf 'CHOSDM regression harness\n'

bash -n "$ROOT/install.sh" "$ROOT/reverse.sh" \
  "$ROOT/scripts/package-release.sh" "$ROOT/tests/wayland-headless.sh" \
  "$ROOT/tests/wayland-input.sh"
sh -n "$ROOT/test.sh" \
  "$ROOT/desktopmod/bin/desktopmod" \
  "$ROOT/desktopmod/bin/desktopmod-open" \
  "$ROOT/desktopmod/bin/desktopmod-watch"

python3 -m unittest discover -s "$ROOT/tests" -v

if [ ! -d "$ROOT/node_modules" ]; then
  printf 'Missing node_modules; run npm ci before the TypeScript checks.\n' >&2
  exit 1
fi
npm test
npm run typecheck
npm run build:web

printf 'All CHOSDM checks passed.\n'
