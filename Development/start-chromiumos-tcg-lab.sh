#!/bin/sh
# Disposable TCG research launcher. The source raw image is never opened for
# writes; every run gets a new qcow2 overlay and a private evidence directory.

set -eu

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
script_path=$script_dir/$(basename -- "$0")
repo_root=$(CDPATH='' cd -- "$script_dir/.." && pwd)

usage() {
  cat <<'EOF'
Usage:
  start-chromiumos-tcg-lab.sh start
  start-chromiumos-tcg-lab.sh run  # foreground QEMU plus interactive HMP monitor
  start-chromiumos-tcg-lab.sh status RUN_DIR
  start-chromiumos-tcg-lab.sh monitor RUN_DIR
  start-chromiumos-tcg-lab.sh screenshot RUN_DIR
  start-chromiumos-tcg-lab.sh watch RUN_DIR
  start-chromiumos-tcg-lab.sh stop RUN_DIR

Environment for `start`:
  CHOSDM_TCG_IMAGE          raw image (default /workspaces/cros-vm/chromiumos_test_image.bin)
  CHOSDM_TCG_RUN_ROOT       evidence root (default wayland-diagnostics/tcg-runs)
  CHOSDM_TCG_RAM_MB         guest RAM (default 2048)
  CHOSDM_TCG_CPUS           guest CPUs (default 2)
  CHOSDM_TCG_SSH_PORT       loopback SSH forward (default 2223)
  CHOSDM_TCG_TIMEOUT_SECONDS bounded watch duration (default 600)

Runs retain their overlay and logs after `watch` or `stop`. Review them before
manually removing the run directory.

`run` attaches QEMU's HMP monitor to the foreground terminal. Send commands
such as `info status` and `screendump /tmp/path/frame.ppm` to that terminal.
`status`, `monitor`, `screenshot`, and `watch` use the Unix HMP monitor created
by detached `start` mode; they do not attach to `run` mode.
EOF
}

fail() {
  printf 'tcg-lab: %s\n' "$*" >&2
  exit 1
}

now_utc() {
  date -u '+%Y-%m-%dT%H:%M:%SZ'
}

run_dir=${2:-}

is_our_qemu_running() {
  [ -n "$run_dir" ] || return 1
  pid_file=$run_dir/qemu.pid
  [ -r "$pid_file" ] || return 1
  qemu_pid=$(cat "$pid_file") || return 1
  case $qemu_pid in *[!0-9]*|'') return 1 ;; esac
  kill -0 "$qemu_pid" 2>/dev/null || return 1
  qemu_args=$(ps -p "$qemu_pid" -o args= 2>/dev/null || true)
  case $qemu_args in *"$run_dir/overlay.qcow2"*) return 0 ;; *) return 1 ;; esac
}

monitor_command() {
  [ -S "$run_dir/monitor.sock" ] || fail "monitor socket is missing: $run_dir/monitor.sock"
  command -v socat >/dev/null 2>&1 || fail 'socat is required to query the QEMU monitor'
  printf '%s\n' "$1" | socat -T 2 - "UNIX-CONNECT:$run_dir/monitor.sock"
}

case ${1:-} in
  _run-qemu)
    [ "$#" -eq 5 ] || fail 'internal foreground QEMU invocation is malformed'
    run_dir=$2
    ram_mb=$3
    cpus=$4
    ssh_port=$5
    exec qemu-system-x86_64 \
      -name chosdm-r144-tcg-lab \
      -machine pc-i440fx-8.2 \
      -accel tcg,thread=multi \
      -cpu max \
      -m "$ram_mb" \
      -smp "$cpus" \
      -device virtio-rng-pci \
      -device virtio-scsi-pci,id=scsi \
      -drive if=none,id=hd,file="$run_dir/overlay.qcow2",format=qcow2,cache=none \
      -device scsi-hd,drive=hd,bootindex=0 \
      -device virtio-net-pci,netdev=net0 \
      -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:$ssh_port-:22" \
      -vga virtio \
      -display none \
      -vnc 127.0.0.1:0 \
      -device usb-ehci,id=ehci \
      -device usb-tablet \
      -device virtio-keyboard-pci \
      -serial "file:$run_dir/serial.log" \
      -monitor stdio \
      -D "$run_dir/qemu-debug.log" \
      -d guest_errors,unimp \
      -pidfile "$run_dir/qemu.pid" \
      2>"$run_dir/qemu-stderr.log"
    ;;

  start|run)
    image=${CHOSDM_TCG_IMAGE:-/workspaces/cros-vm/chromiumos_test_image.bin}
    run_root=${CHOSDM_TCG_RUN_ROOT:-$repo_root/wayland-diagnostics/tcg-runs}
    ram_mb=${CHOSDM_TCG_RAM_MB:-2048}
    cpus=${CHOSDM_TCG_CPUS:-2}
    ssh_port=${CHOSDM_TCG_SSH_PORT:-2223}
    timeout_seconds=${CHOSDM_TCG_TIMEOUT_SECONDS:-600}

    [ -f "$image" ] || fail "raw VM image not found: $image"
    command -v qemu-system-x86_64 >/dev/null 2>&1 || fail 'qemu-system-x86_64 is unavailable'
    command -v qemu-img >/dev/null 2>&1 || fail 'qemu-img is unavailable'
    [ "$1" != run ] || command -v timeout >/dev/null 2>&1 || fail 'timeout is required for bounded foreground runs'
    for value in "$ram_mb" "$cpus" "$ssh_port" "$timeout_seconds"; do
      case $value in ''|*[!0-9]*) fail "numeric configuration expected, got: $value" ;; esac
    done
    [ "$ram_mb" -ge 1024 ] || fail 'RAM must be at least 1024 MiB for this research run'
    [ "$cpus" -ge 1 ] && [ "$cpus" -le 2 ] || fail 'CPUs must be between 1 and the observed 2 host CPUs'
    [ "$ssh_port" -ge 1024 ] && [ "$ssh_port" -le 65535 ] || fail 'SSH forward must be an unprivileged TCP port'
    [ "$timeout_seconds" -ge 60 ] || fail 'watch timeout must be at least 60 seconds'

    mkdir -p "$run_root"
    stamp=$(date -u '+%Y%m%dT%H%M%SZ')
    run_dir=$(mktemp -d "$run_root/run-$stamp-XXXXXX") || fail 'could not create a unique run directory'
    umask 077
    printf '%s\n' "$image" >"$run_dir/source-image.path"
    printf '%s\n' "$timeout_seconds" >"$run_dir/timeout-seconds"
    {
      printf 'started_utc=%s\n' "$(now_utc)"
      printf 'host_arch=%s\n' "$(uname -m)"
      printf 'qemu=%s\n' "$(qemu-system-x86_64 --version | head -n 1)"
      printf 'accelerator=tcg,thread=multi\n'
      printf 'machine=pc-i440fx-8.2\nram_mib=%s\nvcpus=%s\n' "$ram_mb" "$cpus"
      printf 'disk_controller=virtio-scsi-pci plus scsi-hd, bootindex=0\n'
      printf 'network=user plus virtio-net-pci, loopback SSH hostfwd=%s\n' "$ssh_port"
      printf 'vnc=127.0.0.1:5900\n'
      printf 'source_image=%s\n' "$image"
      printf 'source_image_stat='; stat -c '%s bytes, mtime %y' "$image"
      printf 'watch_timeout_seconds=%s\n' "$timeout_seconds"
    } >"$run_dir/config.txt"

    qemu-img create -f qcow2 -F raw -b "$image" "$run_dir/overlay.qcow2" \
      >"$run_dir/overlay-create.log" 2>&1 || fail "overlay creation failed; inspect $run_dir/overlay-create.log"

    launch_qemu() {
      qemu-system-x86_64 \
      -name chosdm-r144-tcg-lab \
      -machine pc-i440fx-8.2 \
      -accel tcg,thread=multi \
      -cpu max \
      -m "$ram_mb" \
      -smp "$cpus" \
      -device virtio-rng-pci \
      -device virtio-scsi-pci,id=scsi \
      -drive if=none,id=hd,file="$run_dir/overlay.qcow2",format=qcow2,cache=none \
      -device scsi-hd,drive=hd,bootindex=0 \
      -device virtio-net-pci,netdev=net0 \
      -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:$ssh_port-:22" \
      -vga virtio \
      -display none \
      -vnc 127.0.0.1:0 \
      -device usb-ehci,id=ehci \
      -device usb-tablet \
      -device virtio-keyboard-pci \
      -serial "file:$run_dir/serial.log" \
      -D "$run_dir/qemu-debug.log" \
      -d guest_errors,unimp \
      -pidfile "$run_dir/qemu.pid" \
      "$@" 2>"$run_dir/qemu-stderr.log"
    }

    if [ "$1" = run ]; then
      printf 'qemu_launch_requested_utc=%s\n' "$(now_utc)" >>"$run_dir/events.log"
      printf 'run_dir=%s\n' "$run_dir"
      printf 'pidfile=%s/qemu.pid\n' "$run_dir"
      printf 'overlay=%s/overlay.qcow2\n' "$run_dir"
      if timeout --foreground "$timeout_seconds" "$script_path" _run-qemu \
        "$run_dir" "$ram_mb" "$cpus" "$ssh_port"; then
        qemu_exit=0
      else
        qemu_exit=$?
      fi
      printf 'qemu_exit_utc=%s exit_status=%s\n' "$(now_utc)" "$qemu_exit" >>"$run_dir/events.log"
      exit "$qemu_exit"
    fi

    launch_qemu -monitor "unix:$run_dir/monitor.sock,server,nowait" -daemonize || {
        printf 'launch_failed_utc=%s\n' "$(now_utc)" >>"$run_dir/events.log"
        fail "QEMU did not start; inspect $run_dir/qemu-stderr.log"
      }
    printf 'qemu_started_utc=%s\n' "$(now_utc)" >>"$run_dir/events.log"
    printf 'run_dir=%s\n' "$run_dir"
    printf 'pid=%s\n' "$(cat "$run_dir/qemu.pid")"
    printf 'overlay=%s\n' "$run_dir/overlay.qcow2"
    printf 'logs=%s\n' "$run_dir"
    ;;

  status)
    [ -n "$run_dir" ] || { usage >&2; exit 2; }
    printf 'time_utc=%s\nrun_dir=%s\n' "$(now_utc)" "$run_dir"
    if is_our_qemu_running; then
      ps -p "$qemu_pid" -o pid=,etime=,stat=,%cpu=,%mem=,rss=,args=
    else
      printf 'qemu=not running (or PID ownership check failed)\n'
    fi
    for log_file in events.log serial.log qemu-stderr.log qemu-debug.log; do
      if [ -f "$run_dir/$log_file" ]; then
        printf '\n--- %s (%s bytes) ---\n' "$log_file" "$(wc -c <"$run_dir/$log_file")"
        tail -n 12 "$run_dir/$log_file" 2>/dev/null || true
      fi
    done
    if [ -f "$run_dir/overlay.qcow2" ]; then
      printf '\noverlay='; du -h "$run_dir/overlay.qcow2" | awk '{print $1}'
    fi
    ;;

  monitor)
    [ -n "$run_dir" ] || { usage >&2; exit 2; }
    is_our_qemu_running || fail 'QEMU is not running or PID ownership check failed'
    printf 'monitor_time_utc=%s\n' "$(now_utc)"
    monitor_command 'info status'
    monitor_command 'info cpus'
    monitor_command 'info block'
    monitor_command 'info network'
    ;;

  screenshot)
    [ -n "$run_dir" ] || { usage >&2; exit 2; }
    is_our_qemu_running || fail 'QEMU is not running or PID ownership check failed'
    screen_file=$run_dir/screen-$(date -u '+%Y%m%dT%H%M%SZ').ppm
    printf 'screendump %s\n' "$screen_file" | socat -T 3 - "UNIX-CONNECT:$run_dir/monitor.sock" \
      >"$run_dir/screenshot-monitor.log" 2>&1 || fail "screendump request failed; inspect $run_dir/screenshot-monitor.log"
    [ -s "$screen_file" ] || fail "QEMU did not create screenshot: $screen_file"
    if command -v convert >/dev/null 2>&1; then
      convert "$screen_file" "${screen_file%.ppm}.png" 2>/dev/null || true
    fi
    printf 'screenshot=%s\n' "$screen_file"
    ;;

  watch)
    [ -n "$run_dir" ] || { usage >&2; exit 2; }
    timeout_seconds=$(cat "$run_dir/timeout-seconds") || fail 'run timeout is missing'
    case $timeout_seconds in *[!0-9]*|'') fail 'invalid run timeout' ;; esac
    start_epoch=$(date +%s)
    printf 'watch_started_utc=%s timeout_seconds=%s\n' "$(now_utc)" "$timeout_seconds" >>"$run_dir/events.log"
    while is_our_qemu_running; do
      current_epoch=$(date +%s)
      elapsed=$((current_epoch - start_epoch))
      printf '\nwatch_elapsed_seconds=%s\n' "$elapsed"
      "$script_path" status "$run_dir"
      "$script_path" screenshot "$run_dir" || true
      [ "$elapsed" -lt "$timeout_seconds" ] || break
      sleep 30
    done
    if is_our_qemu_running; then
      printf 'watch_timeout_utc=%s elapsed_seconds=%s\n' "$(now_utc)" "$elapsed" >>"$run_dir/events.log"
      "$script_path" stop "$run_dir"
      printf 'watch=timeout; QEMU stopped; evidence retained in %s\n' "$run_dir"
    else
      printf 'watch=QEMU exited before timeout; evidence retained in %s\n' "$run_dir"
    fi
    ;;

  stop)
    [ -n "$run_dir" ] || { usage >&2; exit 2; }
    is_our_qemu_running || { printf 'qemu=not running (or PID ownership check failed)\n'; exit 0; }
    printf 'stop_requested_utc=%s\n' "$(now_utc)" >>"$run_dir/events.log"
    monitor_command 'quit' >/dev/null 2>&1 || true
    attempt=0
    while kill -0 "$qemu_pid" 2>/dev/null && [ "$attempt" -lt 10 ]; do
      sleep 1
      attempt=$((attempt + 1))
    done
    if kill -0 "$qemu_pid" 2>/dev/null; then
      qemu_args=$(ps -p "$qemu_pid" -o args= 2>/dev/null || true)
      case $qemu_args in *"$run_dir/overlay.qcow2"*) kill -INT "$qemu_pid" ;; *) fail 'refusing to signal a PID that no longer matches this run' ;; esac
    fi
    printf 'qemu_stopped_utc=%s\n' "$(now_utc)" >>"$run_dir/events.log"
    printf 'qemu=stopped; logs and overlay retained at %s\n' "$run_dir"
    ;;

  *)
    usage >&2
    exit 2
    ;;
esac
