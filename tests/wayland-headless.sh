#!/usr/bin/env bash

set -Eeuo pipefail

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/chosdm-wayland.XXXXXX")
RUNTIME_DIR="$TEST_ROOT/runtime"
BUILD_DIR="$TEST_ROOT/build"
WAYLAND_DISPLAY="wayland-chosdm-$$"
WESTON_PID=""
CLIENT_PID=""

if [[ -n "${CHOSDM_WAYLAND_ARTIFACTS:-}" ]]; then
  LOG_DIR=$CHOSDM_WAYLAND_ARTIFACTS
else
  LOG_DIR=$TEST_ROOT
fi
WESTON_LOG="$LOG_DIR/weston.log"
WESTON_CONSOLE_LOG="$LOG_DIR/weston-console.log"
BUILD_LOG="$LOG_DIR/native-build.log"
PROBE_LOG="$LOG_DIR/client-probe.log"
SMOKE_LOG="$LOG_DIR/client-smoke.log"
DISCONNECT_LOG="$LOG_DIR/client-disconnect.log"

fail() {
  printf 'Headless Wayland test: ERROR: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  local result=$?
  trap - EXIT HUP INT TERM
  if [[ -n "$CLIENT_PID" ]] && kill -0 "$CLIENT_PID" 2>/dev/null; then
    kill "$CLIENT_PID" 2>/dev/null || true
    wait "$CLIENT_PID" 2>/dev/null || true
  fi
  if [[ -n "$WESTON_PID" ]] && kill -0 "$WESTON_PID" 2>/dev/null; then
    kill "$WESTON_PID" 2>/dev/null || true
    wait "$WESTON_PID" 2>/dev/null || true
  fi
  if (( result != 0 )); then
    for log in \
      "$BUILD_LOG" "$WESTON_LOG" "$WESTON_CONSOLE_LOG" \
      "$PROBE_LOG" "$SMOKE_LOG" "$DISCONNECT_LOG"; do
      if [[ -s "$log" ]]; then
        printf '\n--- %s ---\n' "$log" >&2
        sed -n '1,240p' "$log" >&2
      fi
    done
  fi
  rm -rf -- "$TEST_ROOT"
  exit "$result"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

mkdir -p "$RUNTIME_DIR" "$BUILD_DIR" "$LOG_DIR"
chmod 0700 "$RUNTIME_DIR"

for command_name in make pkg-config wayland-scanner weston timeout; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "Required test command is missing: $command_name"
done
pkg-config --exists wayland-client ||
  fail "The wayland-client development package is missing."

cp "$ROOT/native/Makefile" "$ROOT/native/desktopmod-icon.c" "$BUILD_DIR/"
make -C "$BUILD_DIR" desktopmod-icon >"$BUILD_LOG" 2>&1 ||
  fail "The native Wayland client failed to build."
CLIENT="$BUILD_DIR/desktopmod-icon"

export XDG_RUNTIME_DIR="$RUNTIME_DIR"
export WAYLAND_DISPLAY

weston \
  --backend=headless \
  --use-pixman \
  --socket="$WAYLAND_DISPLAY" \
  --idle-time=0 \
  --no-config \
  --log="$WESTON_LOG" >"$WESTON_CONSOLE_LOG" 2>&1 &
WESTON_PID=$!

ready=0
for _ in $(seq 1 100); do
  if [[ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ]]; then
    ready=1
    break
  fi
  kill -0 "$WESTON_PID" 2>/dev/null ||
    fail "Weston exited before creating its Wayland socket."
  sleep 0.1
done
(( ready )) || fail "Timed out waiting for Weston socket."

timeout 15s "$CLIENT" --probe >"$PROBE_LOG" 2>&1 ||
  fail "The client could not connect and inspect the compositor registry."
for global in wl_compositor wl_shm xdg_wm_base; do
  grep -q "^${global} version=" "$PROBE_LOG" ||
    fail "The compositor did not advertise required global $global."
done
grep -q '^ChromeOS shell interface assessment:$' "$PROBE_LOG" ||
  fail "The registry probe omitted the ChromeOS shell interface assessment."
grep -q '^  desktop-layer verdict: NOT ESTABLISHED' "$PROBE_LOG" ||
  fail "The registry probe did not distinguish discovery from desktop integration."
printf 'Registry probe: connected; required globals found.\n'

timeout 15s "$CLIENT" --smoke-test >"$SMOKE_LOG" 2>&1 ||
  fail "The client did not initialize and commit its test surface."
grep -q '^Wayland connection: established$' "$SMOKE_LOG" ||
  fail "The smoke test did not confirm a Wayland connection."
grep -q '^Surface initialization: xdg_toplevel configured$' "$SMOKE_LOG" ||
  fail "The smoke test did not configure an xdg_toplevel."
grep -q '^Rendering initialization: shared-memory buffer committed$' "$SMOKE_LOG" ||
  fail "The smoke test did not commit its shared-memory buffer."
grep -q '^Client disconnection: completed$' "$SMOKE_LOG" ||
  fail "The smoke-test client did not disconnect cleanly."
printf 'Surface and rendering smoke test: passed.\n'
printf 'Input capability: %s\n' \
  "$(sed -n 's/^Input capability: //p' "$SMOKE_LOG" | tail -n 1)"

if grep -q 'pointer capability found and listener registered' "$SMOKE_LOG"; then
  timeout 15s "$CLIENT" --window-preview >"$DISCONNECT_LOG" 2>&1 &
  CLIENT_PID=$!
  opened=0
  for _ in $(seq 1 100); do
    if grep -q 'opening an ordinary xdg_toplevel window' "$DISCONNECT_LOG"; then
      opened=1
      break
    fi
    kill -0 "$CLIENT_PID" 2>/dev/null ||
      fail "The preview client exited before the compositor disconnect test."
    sleep 0.1
  done
  (( opened )) || fail "The preview client did not open its test surface."

  kill "$WESTON_PID"
  wait "$WESTON_PID" 2>/dev/null || true
  WESTON_PID=""
  set +e
  wait "$CLIENT_PID"
  client_status=$?
  set -e
  CLIENT_PID=""
  [[ "$client_status" -eq 1 ]] ||
    fail "Expected client to report compositor disconnection (exit 1), got $client_status."
  grep -q 'Wayland connection closed' "$DISCONNECT_LOG" ||
    fail "The client did not report the compositor disconnect."
  printf 'Server-disconnect handling: passed (expected client exit 1).\n'
else
  printf 'Server-disconnect preview: skipped (Weston exposed no pointer capability).\n'
fi

printf 'Headless Wayland tests passed. This validates generic Wayland only.\n'
