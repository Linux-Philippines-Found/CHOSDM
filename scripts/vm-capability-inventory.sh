#!/bin/sh
# Read-only runtime inventory for the disposable R144 ChromiumOS VM.
# Run as the same unprivileged account that is expected to launch CHOSDM.

set -u

section() {
  printf '\n===== %s =====\n' "$1"
}

run_if_present() {
  command_name=$1
  shift
  if command -v "$command_name" >/dev/null 2>&1; then
    "$command_name" "$@" 2>&1 || printf '[command exited %s]\n' "$?"
  else
    printf '[unavailable: %s]\n' "$command_name"
  fi
}

section 'Inventory identity'
date -u 2>&1 || true
printf 'hostname='; hostname 2>&1 || true
printf 'kernel='; uname -srvmo 2>&1 || true
id 2>&1 || true
printf 'XDG_RUNTIME_DIR=%s\n' "${XDG_RUNTIME_DIR-(unset)}"
printf 'WAYLAND_DISPLAY=%s\n' "${WAYLAND_DISPLAY-(unset)}"
printf 'DBUS_SESSION_BUS_ADDRESS=%s\n' "${DBUS_SESSION_BUS_ADDRESS-(unset)}"

section 'ChromeOS release and board'
if [ -r /etc/lsb-release ]; then
  sed -n '/^CHROMEOS_RELEASE_VERSION=/p; /^CHROMEOS_RELEASE_BOARD=/p; /^CHROMEOS_RELEASE_TRACK=/p; /^CHROMEOS_RELEASE_NAME=/p' /etc/lsb-release
else
  printf '[unavailable: /etc/lsb-release]\n'
fi
section 'User and session processes'
run_if_present who -a
if command -v loginctl >/dev/null 2>&1; then
  loginctl list-sessions --no-pager 2>&1 || printf '[loginctl query failed]\n'
else
  printf '[unavailable: loginctl]\n'
fi
if command -v ps >/dev/null 2>&1; then
  ps -eo user,pid,comm 2>&1 | awk 'NR == 1 || $3 ~ /^(session_manager|chrome|ash)$/ { print }'
else
  printf '[unavailable: ps]\n'
fi

section 'Wayland socket paths and permissions'
for socket_dir in /run/chrome /run/user /run/wayland; do
  [ -d "$socket_dir" ] || continue
  find "$socket_dir" -maxdepth 3 -type s -name 'wayland-*' -print 2>/dev/null
done
for socket_path in /run/chrome/wayland-* /run/user/*/wayland-*; do
  [ -S "$socket_path" ] || continue
  ls -ldn "$socket_path" 2>&1 || true
done
printf 'Supplemental path checks (read-only):\n'
for path in /run/chrome /run/chrome/wayland-0; do
  [ -e "$path" ] && ls -ldn "$path" || printf 'missing/inaccessible: %s\n' "$path"
done

section 'Wayland protocol probe'
probe=${CHOSDM_WAYLAND_PROBE:-./desktopmod-icon}
if [ -x "$probe" ]; then
  printf 'probe=%s\n' "$probe"
  "$probe" --probe 2>&1 || printf '[probe exited %s]\n' "$?"
else
  printf '[not run: executable probe not found at %s]\n' "$probe"
fi

section 'Native executable compatibility'
if [ -n "${CHOSDM_WAYLAND_PROBE:-}" ] && [ -f "$CHOSDM_WAYLAND_PROBE" ]; then
  run_if_present file "$CHOSDM_WAYLAND_PROBE"
  run_if_present readelf -h "$CHOSDM_WAYLAND_PROBE"
  run_if_present readelf -l "$CHOSDM_WAYLAND_PROBE"
  run_if_present ldd "$CHOSDM_WAYLAND_PROBE"
else
  printf '[set CHOSDM_WAYLAND_PROBE to the copied probe path to inspect it]\n'
fi
for library in /usr/lib64/libwayland-client.so.0 /usr/lib/libwayland-client.so.0; do
  [ -e "$library" ] && ls -l "$library"
done

section 'D-Bus services and session introspection'
if command -v busctl >/dev/null 2>&1; then
  busctl --system list --no-pager 2>&1 | awk 'NR == 1 || /org\.chromium\.(SessionManager|Cicerone|Concierge|debugd|Chrome)/ { print }'
else
  printf '[unavailable: busctl]\n'
fi
if command -v dbus-send >/dev/null 2>&1; then
  dbus-send --system --print-reply --dest=org.chromium.SessionManager \
    /org/chromium/SessionManager org.freedesktop.DBus.Introspectable.Introspect 2>&1 ||
    printf '[SessionManager introspection failed or was denied]\n'
else
  printf '[unavailable: dbus-send]\n'
fi
printf 'Mojo: no generic shell command enumerates or binds Chrome/Ash Mojo endpoints; do not infer endpoint absence from this inventory.\n'

section 'Existing CHOSDM installation (read-only commands)'
chosdm=${CHOSDM_PREFIX:-/usr/local/desktopmod}
if [ -x "$chosdm/bin/desktopmod" ]; then
  DESKTOPMOD_PREFIX="$chosdm" "$chosdm/bin/desktopmod" version 2>&1 || true
  DESKTOPMOD_PREFIX="$chosdm" "$chosdm/bin/desktopmod" check 2>&1 || true
else
  printf '[desktopmod CLI not found at %s/bin/desktopmod]\n' "$chosdm"
fi

section 'Inventory end'
printf 'This script only reads system metadata, lists endpoints, runs --probe, and invokes desktopmod version/check. It does not create a Wayland surface or change installation state.\n'
