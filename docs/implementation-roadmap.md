# C-First Implementation Roadmap

## Current status

**Immediate strategy: VM-first runtime investigation.** The attached-HMP TCG harness completed a 600-second run on 2026-12-24; QEMU was terminated at the configured deadline by `timeout` (PID 9653), with wrapper status 124. This resolves the sender only for this run; earlier ~105–110 second SIGTERMs remain unattributed. Late display captures were inactive/black. An SSH banner was observed through the loopback forward, but the documented key was absent and no authenticated guest shell/session was available. No guest release, board, compositor, or desktop capability was observed. Run evidence is under ignored `wayland-diagnostics/tcg-runs/run-20261224T071646Z-Sm57Sm/`. Continue only when legitimate guest authentication is available. Keep hana-rev3 and current Chromium source as separate targets.

- CHOSDM has a browser preview/state model, reversible user-space installer, launch queue, and an experimental C Wayland diagnostic.
- `native/desktopmod-icon.c --probe` enumerates registry globals without creating a surface.
- The userland installer cannot create an Ash-owned layer or access profile App Service.
- Chromium source confirms an Exo remote-shell path but its containers are active desk and system-modal, not wallpaper desktop.
- The repository contains an 11.1 GB raw VM image and QEMU 8.2.2, but the workspace lacks `/dev/kvm`; the checked-in KVM launcher cannot run as written. Earlier TCG runs displayed a Chromium splash; the later attached run showed inactive/black frames. Serial remained silent. The SSH forward returned a banner but did not yield an authenticated shell. Actual target Exo globals remain unverified. Host-side native and project checks pass; this does not establish guest ABI compatibility.

## Gate 0: C probe of existing interfaces (implemented)

The native `--probe` mode reports `zaura_shell` and `zcr_remote_shell_v1/v2` presence and says explicitly that registry discovery does not establish a desktop layer. It does not create a surface. Headless Weston validates the probe formatting/build only, not ChromeOS semantics.

The installer does not install the diagnostic binary. On the existing x86_64 ChromiumOS VM, download the published diagnostic artifact and run it from `/tmp`:

```sh
curl -fL https://github.com/Linux-Philippines-Found/CHOSDM/releases/download/v1.2.3/desktopmod-icon-v1.2.3-x86_64 \
  -o /tmp/desktopmod-icon
chmod 0755 /tmp/desktopmod-icon
test ! -e /usr/local/desktopmod/bin/desktopmod-layer-probe || exit 1
cp /tmp/desktopmod-icon /usr/local/desktopmod/bin/desktopmod-layer-probe
chmod 0755 /usr/local/desktopmod/bin/desktopmod-layer-probe
XDG_RUNTIME_DIR=/run/chrome WAYLAND_DISPLAY=wayland-0 \
  /usr/local/desktopmod/bin/desktopmod-layer-probe --probe
rm -f /usr/local/desktopmod/bin/desktopmod-layer-probe
```

This published binary lists globals but predates the new explicit assessment text in the current source checkout. It was built on Ubuntu, so ChromeOS may reject it if a compatible Wayland client library is unavailable; that loader failure says nothing about Exo's globals. A build from current source adds the summary. Record the full global list and `uname -m`, ChromeOS version, board, and `chrome://version`. Do not run `--window-preview` as a desktop integration test. Neither probe binds remote-shell nor creates a surface.

## Gate 1: Product/platform host decision

Before implementing renderer modules, seek an upstream ChromeOS/Ash feature/API owner. The minimum stock-compatible host feature needs:

- Ash-owned per-root desktop surface and explicit stack slot.
- Chrome/profile adapter and App Service access.
- Startup, visibility, lock/session, display and crash lifecycle.
- A restricted bridge for C-owned model/layout functions.

If no supported host/API can be approved and shipped to stock users, the native desktop feature is blocked. Do not move to a fake overlay or require custom image flashing.

## Gate 2: Contract and C core

In parallel with the platform proposal, implement/test the pure C desktop grid and schema modules without claiming system UI integration:

1. Define coordinate spaces (DIP per display, safe work area, scale and rotation transforms) and desk/shared layout policy.
2. Port or share TypeScript JSON v2 fixtures for clamping, collision/swap, folder membership, selection and migrations.
3. Define the C ABI, message envelope and typed event schemas from [native module design](native-module-design.md).
4. Add table-driven C tests, fuzz the parser, and test crash-safe writes in a temporary profile directory.

This stage is reusable regardless of the eventual host, but it does not display native icons.

## Gate 3: First-party surface proof

Only in an Ash-hosted test target (not a user-facing overlay):

1. Add a dedicated container/controller owned by Ash lifecycle.
2. Render one inert Terminal icon above wallpaper and below an ordinary app window.
3. Verify hit testing only on icon bounds, blank-space pass-through, shelf/overview/lock/sign-in behavior, display removal, and desk switching.
4. Add Ash UI tests for all assertions. Do not call this complete based on a Weston surface or remote-shell test.

## Gate 4: App Service and C bridge

Add one Terminal item after the surface proof:

1. Confirm the Terminal app ID/readiness/icon on the target profile/build.
2. Call `AppServiceProxyAsh::LoadIcon` and `Launch` only through the Chrome/profile adapter.
3. Send a stable app ID and icon/launch result to C; never run shell commands from saved layout.
4. Test removal/disabled app deltas, async icon delivery, permissions, and launch errors.

## Gate 5: Persistence and interactions

Add schema migration, atomic profile storage, one-grid drag/snap, keyboard selection, context menu, one folder, and one simple clock widget. Test accessibility and touch from the beginning. Expand to files, weather and resource widgets only after a host-approved permission/data design.

## Gate 6: Session and release

Require host-managed start on active profile, lock/unlock hiding, crash restart, clean logout and restart persistence. The feature must reach existing users through a normal official ChromeOS update or supported extension mechanism. `install.sh`/`reverse.sh` continue managing only CHOSDM user data/helpers; they must never claim to install an Ash layer or reverse an OS change.

## Acceptance criteria

A release claim requires all of:

- Stock ChromeOS installation, no image replacement and no Crostini dependency.
- Ash-owned view/container verified from platform source and runtime.
- Correct wallpaper < icons < app windows stacking.
- No input stealing from ordinary windows, shell UI, lock screen, or secure surfaces.
- App Service launch and profile persistence.
- CI Ash/UI tests plus end-to-end testing on the supported ChromeOS branch/device.
- Version compatibility and normal-update rollout path documented.
