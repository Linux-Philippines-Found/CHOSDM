# TCG run monitor observations

Run: `run-20261224T071646Z-Sm57Sm`

## 2026-12-24 07:16 UTC

- QEMU HMP `info status`: `VM status: running`.
- HMP `info cpus`: CPU #0 and CPU #1 were present, each with a TCG thread.
- HMP `info block`: the active disk was this run's qcow2 overlay, backed by `/workspaces/cros-vm/chromiumos_test_image.bin`.

## 2026-12-24 07:22 UTC

- HMP `info status`: running.
- HMP `info vnc`: server bound to `127.0.0.1:5900`; VNC authentication none. The listener was loopback-only.
- HMP `info chardev`: serial used a file backend; HMP used stdio.
- QEMU screendump `screen-20261224T072200Z.ppm` showed a black frame with the text “Display output is not active.”

## 2026-12-24 07:23 UTC

- QEMU screendump `screen-20261224T072330Z.ppm` was black. No login/OOBE screen was visible.
- The guest keyboard was not used.

## 2026-12-24 07:26 UTC

- QEMU PID 9654, parent PID 9653 (`timeout --foreground 600`), PGID/SID 9622.
- QEMU state was sleeping between TCG execution bursts; sampled CPU 90.8%, RSS about 2.26 GiB.
- Loopback listeners existed on TCP 2223 (SSH forward), 5900 (VNC), and 6080 (noVNC proxy).
- A one-shot SSH banner scan returned `SSH-2.0-OpenSSH_10.0` banners, but no host key. This establishes an SSH service banner, not authentication or a usable shell.
- `/home/codespace/.ssh/testing_rsa` was absent; no key content was inspected.
- QEMU serial log and guest-error debug log were empty. Overlay size was about 14 MiB.

## Termination

At 07:26:49 UTC, exactly 600 seconds after launch, QEMU logged `terminating on signal 15 from pid 9653 (timeout)`. The launcher recorded exit status 124. This sender and timeout are verified for this run. The base raw image remained unchanged.
