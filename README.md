# CHOSDM

CHOSDM contains a browser desktop interaction preview, a reversible manifest/launcher installer, and an experimental Wayland client.

## Components

- `TypeScript/` - desktop state, rendering, drag/drop, folders, and persistence integration
- `web/` - browser preview UI
- `desktopmod/etc/folders.json` - manifest template
- `desktopmod/bin/desktopmod` - check, sync, status, and rollback CLI
- `desktopmod/bin/desktopmod-open` - resolves an item id and launches its target
- `desktopmod/bin/desktopmod-watch` - consumes the append-only launch queue
- `native/desktopmod-icon.c` - diagnostic plus explicit ordinary-window preview client
- `.github/workflows/build-native.yml` - builds aarch64 and x86_64 clients
- `.github/workflows/wayland-headless.yml` - runs headless compositor and synthetic-input tests

## Preview and drag/drop

Run the browser preview:

```sh
npm ci
npm run serve:web
```

Open `http://localhost:4173` in Chrome. The preview persists its layout in browser local storage and dropped file contents in IndexedDB. It supports pointer/touch icon movement, swaps, dwell/shift folder merging, folder rename/extraction, URL drops, and persistent dropped files when the browser exposes `File` objects and IndexedDB is available.

The preview runs in the browser; it is **not** the ChromeOS system desktop. Browser security restrictions can also limit opening `chrome://` or local file targets.

## ChromeOS installation and removal

The GitHub release installer supports ChromeOS user-space tools on aarch64 and x86-64 when matching release archives exist. It installs under `/usr/local/desktopmod`, verifies the release SHA-256, preserves configuration and logs, and does not change ChromeOS system files or rootfs verification.

```sh
curl -fsSL https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/install.sh -o /tmp/chosdm-install.sh
bash /tmp/chosdm-install.sh
```

If the download command prints an error, run `curl -vI https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/install.sh` to diagnose VM network/DNS/CA access. The installer banner must appear after `bash` starts; no banner means the script was not downloaded or was invoked outside a ChromeOS shell.

Inspect the script first if preferred:

```sh
curl -fsSLO https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/install.sh
less install.sh
bash install.sh
```

Check the installed release and files:

```sh
/usr/local/desktopmod/bin/desktopmod version
/usr/local/desktopmod/bin/desktopmod status
/usr/local/desktopmod/bin/desktopmod check
```

Re-run the installer to upgrade. To uninstall, the script displays its owned paths and asks for confirmation:

```sh
curl -fsSL https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/reverse.sh | bash
```

Configuration, logs, unrelated files, and Files-app shortcuts are preserved by default. See [docs/installation.md](docs/installation.md) for dry-run removal, optional data purging, prerequisites, recovery, release assets, and compatibility limits.

**Important:** this release does not provide native Ash wallpaper desktop icons. `MyFiles/Desktop` is a Files-app directory, not the Ash desktop. The standalone Wayland client is a diagnostic/ordinary-window preview and is not installed by the release installer.

## Launcher queue

Start the watcher manually in the ChromeOS shell:

```sh
/usr/local/desktopmod/bin/desktopmod-watch
```

The watcher does not start automatically at login. Test a launch by appending an id (do not truncate the queue):

```sh
printf 'terminal\n' >>/usr/local/desktopmod/logs/launch.queue
tail -n 20 /usr/local/desktopmod/logs/launcher.log
```

`desktopmod-open` requires a host-specific `DESKTOPMOD_LAUNCH_CMD` or a working `xdg-open` URL handler. ChromeOS does not provide a stable public shell API for launching every ChromeOS, ARC, and Crostini app; verify each target on the actual device.

## Native ChromeOS feasibility

For the source-backed architecture review and approach comparison, see the [native feasibility report](docs/native-feasibility.md).
For the Ash-owned integration, App Service, distribution, and VM-testing roadmap, see [Ash integration roadmap](docs/ash-integration-roadmap.md).
For the source-level Ash classes, lifecycle, stacking, input, and drag/drop findings, see [Ash source integration points](docs/ash-source-integration.md).

ChromeOS Ash includes Exo's Wayland server. The Wayland socket is an IPC endpoint, not permission to insert a surface into the wallpaper/desktop layer.

Two source-level protocol facts are important:

- The standard [xdg-shell protocol](https://wayland.app/protocols/xdg-shell) creates compositor-managed `xdg_toplevel` windows and popups. It has no client request to assign a surface to Ash's wallpaper/desktop layer or choose arbitrary screen coordinates; the compositor controls placement and stacking.
- Chromium Exo exposes a ChromeOS-specific [Aura shell protocol](https://github.com/chromium/chromium/blob/main/components/exo/wayland/protocol/aura-shell.xml). It includes `set_window_bounds` requests and z-order levels `normal`, `floating_window`, `floating_ui_element`, and `security_surface`. Bounds are requests that the compositor may adjust or ignore. None of those levels is a desktop-background/icon role. The [Exo Wayland README](https://github.com/chromium/chromium/blob/main/components/exo/wayland/README.md) describes these as Ash-specific surface extensions.

Therefore, an external client can create an ordinary ChromeOS-managed window (and perhaps request its location using the private Exo protocol when available), but this repository has no supported protocol for placing icon surfaces on the wallpaper beneath app windows. An overlay or borderless window is still a window, would intercept input, and would not satisfy the goal. Implementing actual desktop icons while preserving Ash requires a platform-side Ash/Exo desktop-surface integration or a supported ChromeOS API that provides that role; it cannot be achieved by this standalone client. A real device probe is still needed to establish which Exo globals and permissions a particular ChromeOS build exposes.

The native binary defaults to refusing to open a misleading window. On a device, explicitly run:

```sh
XDG_RUNTIME_DIR=/run/chrome WAYLAND_DISPLAY=wayland-0 \
  /usr/local/desktopmod/bin/desktopmod-icon --probe
```

This lists the globals Exo actually advertises; it does not create a surface or prove desktop integration. For a deliberate ordinary-window smoke test only:

```sh
XDG_RUNTIME_DIR=/run/chrome WAYLAND_DISPLAY=wayland-0 \
  /usr/local/desktopmod/bin/desktopmod-icon --window-preview
```

That preview window is not a desktop icon surface and implements no icon-grid drag/drop.

The "Validate, build, and release CHOSDM" workflow cross-builds diagnostic binaries for aarch64 and x86-64 and packages architecture-specific user-space releases. A verified `vX.Y.Z` tag publishes the assets and `SHA256SUMS`. The diagnostic binaries are not installed by `install.sh`, are ordinary Wayland clients, and have not been verified on Chromebook hardware or against every ChromeOS system-library ABI.

The least invasive working alternatives today are the browser preview for drag/drop experimentation and ChromeOS's own launcher/shelf or Files shortcuts for actual app/file access. Chrome Apps are deprecated; see [Chrome's migration guidance](https://developer.chrome.com/docs/apps/migration/). Neither alternative adds icons to the wallpaper.

The [headless Wayland test guide](docs/wayland-headless-testing.md) explains native compilation and Weston smoke testing. The [interactive input test guide](docs/wayland-input-testing.md) covers synthetic pointer testing and compositor restart behavior. Passing either does not demonstrate Ash wallpaper integration.

## C-First Native Architecture

CHOSDM is being redesigned around independent C modules for desktop state, rendering data, interaction, persistence, widgets, and diagnostics. The current Wayland C client remains a diagnostic only: ChromeOS Exo exposes private window-management interfaces, but the reviewed container mappings do not include the wallpaper desktop layer. Native icons therefore require a first-party Ash host/API shipped to stock ChromeOS; the installer does not install an Ash layer.

Architecture and evidence:

- [C-first system architecture](docs/c-first-architecture.md)
- [ChromeOS communication bridge and interface survey](docs/chromeos-communication-bridge.md)
- [Ash desktop-layer integration](docs/desktop-layer-integration.md)
- [C module boundaries, ABI, IPC and dependencies](docs/native-module-design.md)
- [Staged implementation roadmap](docs/implementation-roadmap.md)
- [Technical risks and release gates](docs/technical-risks.md)

The installer does not install the native diagnostic binary. On an x86_64 VM, inspect advertised interfaces without creating a surface:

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

The published binary reports protocol globals only. It does not prove wallpaper ownership or input stacking. It was built on Ubuntu; ChromeOS may reject it if a compatible Wayland client library is unavailable, which is not evidence that Exo lacks the globals. A build from the current source also prints a remote-shell assessment. Chromium source maps its supported surface containers to the active desk and system-modal UI, not the desktop layer.

### ChromeOS compatibility and breakage risk

Risk is capability-dependent rather than a single probability:

- **Damage to ChromeOS system files or rootfs verification:** low. The installer is user-space only and targets `/usr/local/desktopmod`, temporary prefixes, or explicitly selected paths. It does not request rootfs verification changes. A real ChromeOS policy, permission, or future update could still block installation or remove compatibility.
- **Browser preview regressions:** low to moderate. Browser storage, drag/drop, URL, and file behavior varies by ChromeOS browser version and permissions. It is isolated from Ash and should not place icons on the desktop.
- **Launcher and app-opening failures:** moderate to high. `desktopmod-open` depends on `xdg-open` or host-specific `DESKTOPMOD_LAUNCH_CMD`, and ChromeOS does not provide a stable public shell API for all Chrome, ARC, and Crostini applications.
- **Native desktop-icon failure:** **blocked on existing stock ChromeOS.** CHOSDM has no supported Ash wallpaper-surface role and cannot create desktop icons from an external Wayland client, extension, WebUI, service, or `/usr/local` package. Developer Mode/root do not provide a legitimate plugin API. Patching or injecting Chrome/Ash binaries is unsupported and update-incompatible. The native binary is only an ordinary-window diagnostic preview.
- **Future ChromeOS update breakage:** moderate, especially for private Exo/Aura behavior or system-library ABI changes. Verified release tags and ordinary Wayland protocol tests reduce generic build risk, but do not prove Ash integration.

A current simulated Weston run passed native compilation, registry discovery, `xdg_toplevel` setup, shared-memory rendering, and generic compositor behavior. The container's interactive X11 pointer simulation did not deliver pointer enter and did not complete synthetic click coverage. These results do not simulate Ash, Exo, ChromeOS permissions, desktop stacking, or app launching. Do not interpret a passing Weston test as evidence that CHOSDM can safely add icons to ChromeOS's desktop.

There is no stock-ChromeOS deployment path to genuine desktop icons without a first-party Ash feature or official platform API. A custom ChromiumOS image or rootfs/binary patch may prove source feasibility but cannot satisfy the existing-installation mission. Users should not flash or replace ChromeOS to use CHOSDM's native icon concept.

## Installer output

The installer and uninstaller always print a CHOSDM banner and named progress steps. Example successful installation:

```text
========================================
  CHOSDM Installer
  ChromeOS user-space release setup
========================================
CHOSDM installer: [environment checks] Validating installation target and ChromeOS environment...
CHOSDM installer: [architecture detection] Selected x86_64 architecture...
CHOSDM installer: [release selection] Preparing CHOSDM release v1.2.3.
CHOSDM installer: [downloads] Downloading SHA256SUMS and chosdm-v1.2.3-x86_64.tar.gz...
CHOSDM installer: [verification] Verifying release checksum and package contents...
CHOSDM installer: [configuration] Installing the initial configuration or preserving the existing manifest...
CHOSDM installer: [completion] CHOSDM installation completed successfully.
CHOSDM installer: Installed version: v1.2.3
```

Example uninstallation:

```text
========================================
  CHOSDM Uninstaller
  ChromeOS user-space removal
========================================
CHOSDM uninstaller: [ownership scan] Loading CHOSDM ownership information...
CHOSDM uninstaller: [removal plan] Preparing a complete list of CHOSDM-owned paths...
CHOSDM uninstaller: [removal] Removing CHOSDM-owned links and release files...
CHOSDM uninstaller: [cleanup] Finalizing removal and reporting preserved or purged user data...
CHOSDM removed. Configuration and logs were preserved.
```

Failures identify the active step and direct the user to terminal output and `<prefix>/logs`. The scripts do not ask for secrets or require interactive input when `--yes` is used for uninstall or when called by `curl | bash`.

## Automated checks

```sh
npm ci
sh ./test.sh
```

Installer tests use temporary prefixes and mocked release downloads; they do not touch `/usr/local/desktopmod` or a Chromebook installation.
