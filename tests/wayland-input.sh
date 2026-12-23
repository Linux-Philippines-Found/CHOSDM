#!/usr/bin/env bash

set -Eeuo pipefail

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd -P)
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/chosdm-wayland-input.XXXXXX")
RUNTIME_DIR="$TEST_ROOT/runtime"
BUILD_DIR="$TEST_ROOT/build"
WAYLAND_DISPLAY="wayland-chosdm-input-$$"
X_DISPLAY_FILE="$TEST_ROOT/x-display"
XVFB_PID=""
WESTON_PID=""
CLIENT_PID=""

if [[ -n "${CHOSDM_WAYLAND_ARTIFACTS:-}" ]]; then
  LOG_DIR=$CHOSDM_WAYLAND_ARTIFACTS
else
  LOG_DIR=$TEST_ROOT
fi
BUILD_LOG="$LOG_DIR/native-build.log"
XVFB_LOG="$LOG_DIR/xvfb.log"
WESTON_LOG="$LOG_DIR/weston-input.log"
WESTON_CONSOLE_LOG="$LOG_DIR/weston-input-console.log"
CLIENT_LOG="$LOG_DIR/client-input.log"
RESTART_LOG="$LOG_DIR/weston-recovery.log"
RECOVERY_CLIENT_LOG="$LOG_DIR/client-recovery.log"
ACTION_LOG="$LOG_DIR/synthetic-input.log"

fail() {
  printf 'Interactive Wayland test: ERROR: %s\n' "$*" >&2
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
  if [[ -n "$XVFB_PID" ]] && kill -0 "$XVFB_PID" 2>/dev/null; then
    kill "$XVFB_PID" 2>/dev/null || true
    wait "$XVFB_PID" 2>/dev/null || true
  fi
  if (( result != 0 )); then
    for log in \
      "$BUILD_LOG" "$XVFB_LOG" "$WESTON_LOG" "$WESTON_CONSOLE_LOG" \
      "$CLIENT_LOG" "$RESTART_LOG" "$RECOVERY_CLIENT_LOG" "$ACTION_LOG"; do
      if [[ -s "$log" ]]; then
        printf '\n--- %s ---\n' "$log" >&2
        sed -n '1,240p' "$log" >&2
      fi
    done
  fi
  rm -rf -- "$TEST_ROOT"
  exit "$result"
}

wait_for_log() {
  local file=$1 pattern=$2
  for _ in $(seq 1 100); do
    grep -q "$pattern" "$file" 2>/dev/null && return 0
    if [[ -n "$CLIENT_PID" ]] && ! kill -0 "$CLIENT_PID" 2>/dev/null; then
      return 1
    fi
    sleep 0.1
  done
  return 1
}

start_weston() {
  local weston_log=$1 console_log=$2
  weston \
    --backend=x11 \
    --renderer=pixman \
    --width=800 \
    --height=600 \
    --socket="$WAYLAND_DISPLAY" \
    --idle-time=0 \
    --no-config \
    --log="$weston_log" >"$console_log" 2>&1 &
  WESTON_PID=$!

  for _ in $(seq 1 100); do
    if [[ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ]]; then
      return 0
    fi
    kill -0 "$WESTON_PID" 2>/dev/null ||
      fail "Weston exited before creating its Wayland socket."
    sleep 0.1
  done
  fail "Timed out waiting for Weston socket."
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

mkdir -p "$RUNTIME_DIR" "$BUILD_DIR" "$LOG_DIR"
chmod 0700 "$RUNTIME_DIR"

for command_name in make pkg-config wayland-scanner weston Xvfb xdotool timeout; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "Required test command is missing: $command_name"
done
pkg-config --exists wayland-client ||
  fail "The wayland-client development package is missing."

cp "$ROOT/native/Makefile" "$ROOT/native/desktopmod-icon.c" "$BUILD_DIR/"
make -C "$BUILD_DIR" desktopmod-icon >"$BUILD_LOG" 2>&1 ||
  fail "The native Wayland client failed to build."
CLIENT="$BUILD_DIR/desktopmod-icon"

Xvfb -displayfd 3 -screen 0 1024x768x24 -nolisten tcp -noreset \
  3>"$X_DISPLAY_FILE" >"$XVFB_LOG" 2>&1 &
XVFB_PID=$!
for _ in $(seq 1 100); do
  [[ -s "$X_DISPLAY_FILE" ]] && break
  kill -0 "$XVFB_PID" 2>/dev/null || fail "Xvfb exited before selecting a display."
  sleep 0.1
done
[[ -s "$X_DISPLAY_FILE" ]] || fail "Timed out waiting for Xvfb display allocation."
export DISPLAY=":$(cat "$X_DISPLAY_FILE")"
export XDG_RUNTIME_DIR="$RUNTIME_DIR"
export WAYLAND_DISPLAY

start_weston "$WESTON_LOG" "$WESTON_CONSOLE_LOG"

PREFIX="$TEST_ROOT/client-prefix"
mkdir -p "$PREFIX/logs"
DESKTOPMOD_PREFIX="$PREFIX" \
  DESKTOPMOD_WAYLAND_INPUT_TRACE=1 \
  timeout 60s "$CLIENT" --window-preview >"$CLIENT_LOG" 2>&1 &
CLIENT_PID=$!
wait_for_log "$CLIENT_LOG" 'input: surface committed' ||
  fail "The client did not configure and commit its preview surface."

printf 'Move pointer to test surface: x=400 y=300\n' >>"$ACTION_LOG"
xdotool mousemove --sync 400 300
wait_for_log "$CLIENT_LOG" 'input: pointer enter' ||
  fail "Synthetic movement did not produce pointer enter."
wait_for_log "$CLIENT_LOG" 'input: pointer motion' ||
  fail "Synthetic movement did not produce pointer motion."

printf 'Click test surface: button=1 at x=400 y=300\n' >>"$ACTION_LOG"
xdotool click --clearmodifiers 1
xdotool click --clearmodifiers 1
wait_for_log "$CLIENT_LOG" 'input: pointer button=272 state=pressed' ||
  fail "Synthetic click did not produce a left-button press."
wait_for_log "$CLIENT_LOG" 'input: pointer button=272 state=released' ||
  fail "Synthetic click did not produce a left-button release."
[[ -f "$PREFIX/logs/launch.queue" ]] ||
  fail "The test surface did not receive the click activation."
[[ $(cat "$PREFIX/logs/launch.queue") == terminal ]] ||
  fail "The click did not enqueue exactly one terminal activation."

printf 'Move pointer outside Weston output: x=900 y=700\n' >>"$ACTION_LOG"
xdotool mousemove --sync 900 700
wait_for_log "$CLIENT_LOG" 'input: pointer leave' ||
  fail "Moving outside the output did not produce pointer leave."
printf 'Synthetic pointer events passed: enter, motion, button press, button release, leave.\n'

kill "$WESTON_PID"
wait "$WESTON_PID" 2>/dev/null || true
WESTON_PID=""
set +e
wait "$CLIENT_PID"
client_status=$?
set -e
CLIENT_PID=""
[[ "$client_status" -eq 1 ]] ||
  fail "Expected disconnected client exit status 1; received $client_status."
grep -q 'Wayland connection closed' "$CLIENT_LOG" ||
  fail "The client did not report compositor disconnection."
printf 'Compositor disconnect detected; current client exits explicitly (status 1).\n'

start_weston "$RESTART_LOG" "$LOG_DIR/weston-recovery-console.log"
timeout 15s "$CLIENT" --smoke-test >"$RECOVERY_CLIENT_LOG" 2>&1 ||
  fail "A new client could not connect after Weston restarted."
grep -q '^Wayland connection: established$' "$RECOVERY_CLIENT_LOG" ||
  fail "Recovery smoke test did not confirm a new Wayland connection."
printf 'Recovery verified by starting a fresh client after compositor restart.\n'
printf 'Interactive input tests passed. No Ash behavior is tested.\n'
