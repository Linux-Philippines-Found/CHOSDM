# VM Capability Results

## Target and evidence state

Target: disposable x86_64 ChromiumOS VM, expected as `R144-16481.0.0` by the repository setup script. The guest version and board were not verified during this session.

**Runtime status: TCG PROCESS PERSISTENCE VERIFIED FOR 600 SECONDS; GUEST SESSION AND CAPABILITIES NOT OBSERVED.** On 2026-12-24, the attached-HMP harness remained active for its complete 600-second window. QEMU logged `terminating on signal 15 from pid 9653 (timeout)` at the deadline and the wrapper recorded exit status 124. Screenshots late in the run were black, one stating “Display output is not active.” An SSH banner was returned through the loopback forward, but no key or authenticated shell was available. Earlier short runs still have unknown SIGTERM senders. The base image was protected by a qcow2 overlay and remained unchanged. Full observations are in [VM laboratory](vm-laboratory.md) and `wayland-diagnostics/tcg-runs/run-20261224T071646Z-Sm57Sm/` (ignored local evidence).

Do not merge these results with hana-rev3 (aarch64, 16267.66.0 / Chrome 137) or current Chromium main. Record the actual VM `/etc/lsb-release` and `uname` output even if they differ from the expected VM version/architecture.

## Capture metadata

| Field | Runtime result | Evidence artifact / line | Status |
|---|---|---|---|
| UTC observation time | 2026-12-24 host inspection and boot attempt | This document; see VM laboratory | Host only |
| ChromiumOS version | — | — | Not observed in guest |
| Board | — | — | Not observed in guest |
| Kernel architecture | Host: x86_64 Linux; guest: — | `uname -a` on host; no guest shell | Host observed; guest not observed |
| Chrome version/build | — | — | Not observed |
| Account UID/name and groups | — | — | Not observed |
| Active user/session process evidence | — | — | Not observed |
| Probe source commit and SHA-256 | Working tree was built; artifact removed after host checks | `make -C native clean all`; see test summary in the laboratory record | Build observed; hash not retained |

## Host and VM access observations

| Check | Actual result | Status / interpretation |
|---|---|---|
| Existing VM image | `/workspaces/cros-vm/chromiumos_test_image.bin`, raw, 11,102,403,072 bytes | Observed; does not identify guest release |
| QEMU | QEMU 8.2.2; TCG and KVM advertised | Observed on host |
| KVM device | `/dev/kvm` absent | Observed; repository launch path cannot start as written |
| Repository start script | Stopped at KVM preflight; `sudo` reported no-new-privileges restriction | Observed; no host permission change attempted |
| TCG configuration | `pc-i440fx-8.2`, `tcg,thread=multi`, `cpu max`, 2 vCPUs, 2048 MiB; virtio-SCSI/SCSI disk, virtio NIC, virtio VGA | Observed in QEMU process arguments; resource choice based on 2 host CPUs and ~2.6 GiB available memory |
| TCG overlay | Multiple qcow2 overlays, each backed by the raw image | Observed; source image size and mtime unchanged |
| Guest console | Firmware/kernel handoff followed by a 1280×800 Chromium startup splash | Observed via QEMU screendump; rootfs/userspace completion and exact guest identity not established |
| Serial/debug output | Serial log empty; QEMU debug log had no guest-error lines | Observed; empty serial is not evidence of a hang |
| SSH/VNC forwarding | Loopback listeners at 127.0.0.1:2223 and :5900; SSH returned `SSH-2.0-OpenSSH_10.0` | Banner only; no host key/authenticated shell. `/home/codespace/.ssh/testing_rsa` absent; key content not inspected |
| QEMU termination | Earlier runs: SIGTERM, status 0 at ~105–110 seconds. Attached-HMP run: SIGTERM from PID 9653 (`timeout`) after 600 seconds; wrapper status 124 | Sender verified for attached-HMP run only; earlier senders unknown |
| Latest run | Started 07:16:49 UTC; running at 07:16 and 07:22; inactive/black frames at 07:22/07:23; timeout exit at 07:26:49 | Observed; no login/Ash session |
| Host noVNC | Loopback VNC at :5900; proxy at :6080 served `/vnc.html` with HTTP 200 during run | Host endpoint observed; does not establish guest login/session |
| Host-to-guest file transfer | No `virtiofs`, 9p, `-fsdev`, or `-virtfs` configured | No shared folder; no diagnostic transferred |
| Guest release/session | Not read | Not observed |

## Boot milestones

| Milestone | Timestamp/duration | Evidence | Status |
|---|---|---|---|
| QEMU launch | 06:30:00 UTC | Run log/process arguments | Reached |
| Firmware/bootloader | First TCG attempt; SeaBIOS and kernel load captured | QEMU screen capture | Reached |
| Kernel handoff | First TCG attempt | Screen showed `Booting the kernel.` | Reached |
| Graphical Chromium startup | Latest run, 06:31:19 UTC | 1280×800 QEMU screendump showed Chromium splash | Observed; exact userspace milestone unverified |
| Root filesystem | — | No guest shell or boot log evidence | Unknown |
| ChromeOS userspace / login | — | No login frame or guest shell | Not reached or not observable before termination |
| Authenticated session | — | None | Not reached |
| Capability inventory | — | No guest-side invocation | Not run |

The attached-HMP harness completed its full ten-minute window. Its termination sender is known: QEMU reports PID 9653 (`timeout`) and the wrapper reports status 124 at the configured 600-second deadline. This does not identify the sender for earlier detached/quiet runs. Evidence is retained under ignored path `wayland-diagnostics/tcg-runs/run-20261224T071646Z-Sm57Sm/`, including HMP notes, process observations, screenshots, stderr, serial/debug logs, config, and timestamps.

## Configuration comparison

| Configuration | Differences | Outcome | Interpretation |
|---|---|---|---|
| Earlier PTY/HMP run, 2 GiB, 2 vCPUs, TCG, virtio disk | Direct virtio disk; no SSH host forwarding; HMP attached to terminal | Remained alive for over five minutes; screenshot stayed at `Booting the kernel.` in the retained observation window | Serial/framebuffer did not establish rootfs or userspace progress; useful evidence that an attached monitor can outlive the shorter runs |
| Current quiet/detached TCG runs | QEMU 8.2.2, `pc-i440fx-8.2`, multithreaded TCG, `cpu max`, 2 GiB/2 vCPUs, repo SCSI topology, loopback VNC/SSH, qcow2 overlay | Chromium splash observed; QEMU received SIGTERM after about 105–110 seconds | Guest made more graphical progress; process lifetime ended before login |
| Initial dual-monitor harness attempt | Added stdio HMP alongside a Unix HMP monitor | QEMU rejected use of stdio by multiple character devices; no guest boot | Harness argument/configuration error; fixed by making `run` use a single stdio monitor |
| Corrected one-monitor `run` mode | Single stdio HMP, workspace-persistent run directory, configurable 600-second `timeout` | Completed 600 seconds; HMP showed running at 07:16/07:22; ended at deadline with SIGTERM from timeout | Harness persistence verified; guest login/capability inventory remain unobserved |

## Host tooling checks (not guest results)

| Command/check | Result | Limit |
|---|---|---|
| `make -C native clean all` | Passed with `-O2 -Wall -Wextra`; no compiler warnings | Built for the x86_64 Ubuntu workspace |
| `file`, `readelf -h/-l`, `ldd` on the probe | ELF64 x86-64 PIE; interpreter `/lib64/ld-linux-x86-64.so.2`; dynamic Wayland client, libc, and libffi dependencies | Does not prove ChromeOS loader/library compatibility |
| Host `./native/desktopmod-icon --probe` | Failed to connect because the host has no valid `XDG_RUNTIME_DIR`/Wayland session | Host-only negative; says nothing about Exo |
| `sh test.sh` | Passed: shell syntax checks, 19 Python installer tests, 15 TypeScript tests, TypeScript typecheck, web build | Repository checks only; no ChromeOS guest test |
| `git diff --check` | Passed | Whitespace check only |

The first sandboxed `sh test.sh` attempt passed the Python suite, then Node hit `listen EPERM` creating its local IPC pipe. The full command passed when rerun with the required elevated execution. Generated native build files and the temporary VM overlay/screenshots were removed afterward.

## Runtime interface inventory

| Capability | Actual observation | Source-derived expectation (separate) | Status |
|---|---|---|---|
| Wayland socket path(s) | — | Exo socket path is build/session dependent; repository docs previously expect `/run/chrome/wayland-0`. | Not observed |
| Socket owner/group/mode | — | Access is governed first by Unix socket permissions. | Not observed |
| Probe connection result as normal user | — | A successful connection proves socket access only. | Not observed |
| `wl_compositor` / `wl_shm` / `xdg_wm_base` advertisement and bind | — | `xdg-shell` normally supplies a toplevel role, not wallpaper placement. | Not observed |
| `wl_seat` capabilities | — | A seat capability does not imply global desktop input access. | Not observed |
| `zaura_shell` advertisement | — | Private window-management API; advertisement does not prove a desktop role or successful requests. | Not observed |
| `zcr_remote_shell_v1/v2` advertisement | — | Current source documents the interface for ARC++; target socket exposure must be measured. | Not observed |
| Private protocol binding/authorization | — | Current probe lists globals and does not bind Aura or remote-shell. | Not tested |
| System D-Bus service names | — | Services are purpose-specific and policy-controlled. | Not observed |
| `org.chromium.SessionManager` introspection | — | An introspection error is ambiguous; it is not proof that the service is absent. | Not observed |
| Mojo endpoint inventory | — | There is no generic shell-level Mojo endpoint enumeration. | Not publicly enumerable |
| Native ELF interpreter/libraries | — | Host-built x86_64 ELF may not match the VM loader or Wayland client ABI. | Not observed |
| Existing CHOSDM version/check | — | CLI `version` and `check` are read-only. | Not observed |

## Surface and desktop behavior

No surface role, stacking, input, or session lifecycle behavior has been tested in the guest. The late black/inactive-display frames are not an Ash observation.

| Experiment | Connection/role | Stacking | Input | Lock/unlock | Persistent session | Status |
|---|---|---|---|---|---|---|
| xdg-shell role smoke test | — | — | — | — | — | Not run |
| Other advertised Aura role | — | — | — | — | — | Not run |
| Remote-shell (only if advertised and accessible) | — | — | — | — | — | Not run |
| Existing desktop-related interface | — | — | — | — | — | Not discovered/tested |
| Qualifying wallpaper-level integration | — | — | — | — | — | Not established |

## Evidence discipline

- **Observed** means the VM command/result is captured and linked above.
- **Source-derived** means supported by a named source revision, not by this VM run.
- **Inferred** means an interpretation of observed/source evidence.
- **Untested** means no relevant VM result exists.

A registry global alone cannot mark a surface role authorized. A created ordinary xdg toplevel cannot mark wallpaper integration successful. The desktop proof requires all six acceptance properties in [desktop-proof-of-concept](desktop-proof-of-concept.md).
