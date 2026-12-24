# CHOSDM VM-First Integration Laboratory

## Scope and target separation

The immediate runtime target is the disposable x86_64 ChromiumOS VM, expected to report `R144-16481.0.0`. It is a research/compatibility target. It does not establish final deployment on stock physical devices. Keep hana-rev3 (aarch64, ChromeOS 16267.66.0 / Chrome 137) results in a separate report. Current Chromium source is a third, source-only reference.

## Workspace and TCG boot attempts (2026-12-24)

The current workspace is an x86_64 Linux host with QEMU, `qemu-img`, `wayland-scanner`, and the Wayland client development package. An existing 11.1 GB raw image is present at `/workspaces/cros-vm/chromiumos_test_image.bin`; its path matches the repository launch script. The image metadata alone does not verify its guest version or board.

No QEMU process or listener on the documented SSH/VNC ports was active at baseline, and `/dev/kvm` is absent. `./Development/start-chromiumos.sh` stopped at its KVM preflight; `sudo` also cannot elevate in this container (`no new privileges`). The QEMU binary advertises TCG, so I made a temporary qcow2 overlay under `/tmp` backed by the existing raw image and booted it with TCG. QEMU reached the bootloader and displayed `Loading vmlinuz...`, an early kernel console, and `Booting the kernel.` A loopback SSH-forward attempt produced no SSH host key during the check. The console did not reach a visible login or Ash session during the bounded run. QEMU was stopped, the overlay and screenshots were removed, and the original image remained at the same size and modification time.

The later controlled attempt used the repository's SCSI disk topology with `pc-i440fx-8.2`, QEMU 8.2.2, `-accel tcg,thread=multi`, `-cpu max`, 2 vCPUs, and 2048 MiB RAM. At launch, the host had 2 logical CPUs and about 2.6 GiB available memory, so 4–16 GiB guest settings were not safe. The disk was a new qcow2 overlay; the original image remained the backing file. QEMU's VGA/VNC output and an SSH forward were bound to loopback. The latest run's SSH forward returned an `SSH-2.0-OpenSSH_10.0` banner, but no host key or authenticated shell was obtained.

Captured frames in earlier runs showed a Chromium startup splash at 1280×800. This is evidence of guest graphical output after kernel handoff, but not proof that the root filesystem, full ChromiumOS userspace, login screen, or Ash session completed startup. `serial.log` remained empty; that alone does not indicate a kernel failure. QEMU's debug log had no guest-error entries. Its stderr contained host PipeWire configuration warnings. Earlier detached or quiet foreground runs logged `terminating on signal 15` and exited with status 0 after about 105–110 seconds; their signal senders remain unknown. The later attached-HMP run lasted the full 600 seconds. At the configured deadline, QEMU logged `terminating on signal 15 from pid 9653 (timeout)` and the wrapper recorded status 124. This verifies the sender for the 600-second run only, not for earlier runs.

The latest observed run began at 2026-12-24 06:30:00 UTC. Its screenshot at 06:31:19 showed the Chromium splash; QEMU exited at 06:31:47 after SIGTERM. Peak sampled process state was about 1.8 GiB RSS and 145% CPU. Its overlay was about 5.7 MiB. The raw image remained 11,102,403,072 bytes with its original modification time. Other runs at 06:16, 06:21, and 06:24 showed the same splash and the same approximate SIGTERM lifetime.

Earlier transient evidence was written under `/tmp/chosdm-tcg-runs/` and is no longer available. The successful attached-HMP run is durably recorded under the ignored workspace path `wayland-diagnostics/tcg-runs/run-20261224T071646Z-Sm57Sm/`. The harness is [start-chromiumos-tcg-lab.sh](../Development/start-chromiumos-tcg-lab.sh). Its `run` mode attaches one HMP monitor to the foreground PTY and wraps QEMU with the configured timeout; this exact mode completed its full ten-minute run. HMP reported the VM running at 07:16 and 07:22. Frames at 07:22 and 07:23 showed “Display output is not active” and a black image. No guest keyboard input was sent. At 07:26 the SSH forward returned a banner, but the documented test key was absent and no login was performed. The timeout ended the run at 07:26:49.

This run configured no `virtiofs`, 9p, `-fsdev`, or `-virtfs` host-share device. It provided the qcow2 disk, user-mode network with loopback SSH forwarding, serial-to-file, HMP, and loopback VNC only. No diagnostic was transferred or run inside the guest. The SSH banner and VNC listener do not establish guest identity, user authorization, or ChromeOS capability results.

These are host/boot observations, not an R144 guest inventory. No ChromeOS version, board, session identity, Wayland socket, global, D-Bus endpoint, CHOSDM installation, or wallpaper behavior was observed. The project's setup script defaults to R144-16481.0.0; the image's guest metadata remains unverified. The ChromiumOS [prebuilt VM guide](https://www.chromium.org/chromium-os/developer-library/guides/containers/prebuilt-vm-guide/) uses that version as an example and documents the QEMU/KVM workflow, but does not identify this local image's buildspec or prove TCG session behavior.

**Next access boundary:** the ten-minute attached-monitor experiment is complete. Continue the guest inventory only after obtaining a legitimate authenticated route, such as the documented fake-user SSH setup with its authorized test key or an interactive guest login. `/home/codespace/.ssh/testing_rsa` was absent; no key contents were inspected. Do not infer guest release, board, session, Wayland, D-Bus, or CHOSDM state from host output.

The setup script names `R144-16481.0.0`, but this boot attempt did not verify that release. No R144-matched Chromium source revision was obtained. The existing ChromeOS 137 source pin and current-main references in the other architecture documents remain separate and are not evidence for this VM.

## Safety boundary

Run the inventory as the ordinary logged-in ChromeOS user first. Root can bypass socket permissions and would give misleading authorization results. A second explicitly labeled root comparison is optional; never combine it with the user result. The inventory is read-only: it lists release/session/socket information, enumerates D-Bus names, attempts D-Bus introspection, runs `desktopmod-icon --probe`, and runs CHOSDM `version`/`check`. It does not start a window, alter the install, call `sync`, change policy, or edit system files.

## Prepare the C probe

Preferred: build the current C source in the repository's Linux workspace with `make -C native desktopmod-icon`, then transfer both `native/desktopmod-icon` and `scripts/vm-capability-inventory.sh` using a documented VM-supported transfer mechanism when available. The current run configured no shared folder, and no noVNC file-transfer capability was verified. An authenticated SSH route can be used if one is legitimately available. Place them in `/tmp/chosdm-lab` and name the script `vm-capability-inventory.sh`. If the VM has compatible build tools, the same `make -C native desktopmod-icon` command can build locally; still transfer the collector script. Do not install the probe under `/usr/local`; keep lab files in `/tmp/chosdm-lab`.

Before running, record the source revision and executable checksum on the build side:

```sh
git rev-parse HEAD
sha256sum native/desktopmod-icon
file native/desktopmod-icon
readelf -l native/desktopmod-icon
```

On the VM, compare its own `file`, ELF machine, interpreter and `ldd` output. A loader or library failure is an executable compatibility result, not evidence about Exo protocol support.

## Run runtime inventory

From the VM VT-2 shell, as the non-root account expected to run CHOSDM:

```sh
cd /tmp/chosdm-lab
chmod 0755 ./desktopmod-icon ./vm-capability-inventory.sh
CHOSDM_WAYLAND_PROBE="$PWD/desktopmod-icon" \
  sh ./vm-capability-inventory.sh | tee "inventory-$(date -u +%Y%m%dT%H%M%SZ).txt"
```

The collector reports the actual `/etc/lsb-release` values, identity, session processes, socket paths/permissions, globals and bind results, relevant system D-Bus names, `SessionManager` introspection response, executable compatibility, and CHOSDM `version`/`check`. It explicitly reports that a generic shell cannot enumerate Chrome/Ash Mojo endpoints.

If no globals are found, first inspect `XDG_RUNTIME_DIR`, `WAYLAND_DISPLAY`, socket ownership, and access as this same account. Only after recording that result, retry the probe with a discovered socket path:

```sh
XDG_RUNTIME_DIR=/run/chrome WAYLAND_DISPLAY=wayland-0 \
  ./desktopmod-icon --probe
```

Do not assume that `/run/chrome/wayland-0` is the active socket; use the collector's socket listing. Do not use root for the primary result. If the VM account cannot read `/run/chrome`, record the denial rather than changing socket permissions.

## D-Bus, Mojo and extensions

The script requests a read-only `Introspect` on `org.chromium.SessionManager`; failure may mean service absence, policy denial, name/path mismatch, or lack of system bus access. Preserve exact stderr and do not infer a complete service inventory from the filtered names. If `busctl` is installed, it prints only service names matching likely ChromeOS session/VM entries.

Mojo is not generally discoverable as a public system-bus registry. Record any specific endpoint only when its owning component/source or supported diagnostic provides it. Do not use guessed service names, debug interfaces, or privileged calls as a substitute.

Extension/system-extension and accessibility capabilities should be recorded from the VM's installed/policy-visible Chrome UI and documented extension APIs. Do not install or enable an extension during the first inventory. A Chrome extension/native-messaging test is a separate opt-in experiment, because it changes the VM's extension/host setup.

## Observation handling

Copy the raw output into [VM capability results](vm-capability-results.md) or attach it as a clearly named lab artifact. Mark each field `observed`, `denied`, `unavailable`, or `not tested`. Keep expected/source-derived behavior in a separate column. Never fill a runtime row from Chromium `main` or from hana-rev3.

After the inventory, follow [surface role experiments](surface-role-experiments.md). The first visible/stacking experiment is gated on finding a legitimate role beyond ordinary xdg-shell; do not interpret a normal app window as a desktop proof. [Desktop proof-of-concept](desktop-proof-of-concept.md) remains explicitly blocked until a qualifying interface is observed.
