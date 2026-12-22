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

## Preview and drag/drop

Run the browser preview:

```sh
npm ci
npm run serve:web
```

Open `http://localhost:4173` in Chrome. The preview persists its layout in browser local storage and dropped file contents in IndexedDB. It supports pointer/touch icon movement, swaps, dwell/shift folder merging, folder rename/extraction, URL drops, and persistent dropped files when the browser exposes `File` objects and IndexedDB is available.

The preview runs in the browser; it is **not** the ChromeOS system desktop. Browser security restrictions can also limit opening `chrome://` or local file targets.

## ChromeOS install and reversal

The system install writes under `/usr/local/desktopmod` and the ChromeOS user's `MyFiles/Desktop`. It may require root in the target shell. Review the resolved paths and output; do not install if they are not the intended locations:

```sh
sh ./install.sh
/usr/local/desktopmod/bin/desktopmod check
/usr/local/desktopmod/bin/desktopmod status
```

The installer saves pre-install copies and records files it creates. Reverse a new installation with:

```sh
sh ./reverse.sh --yes
```

This restores files that existed before install, removes files CHOSDM created, and leaves unrelated files alone. Existing installations without `.rollback` data are deliberately not deleted automatically. Install the optional Wayland binary only after the installer has recorded the target path; it will be included in reversal:

```sh
sha256sum -c desktopmod-icon.sha256
install -m 0755 desktopmod-icon /usr/local/desktopmod/bin/desktopmod-icon
```

The queue and launcher log are group-writable by `chronos` when that group is available, so the session user can append activations even when installation was performed as root.

`MyFiles/Desktop` is a directory in the ChromeOS Files app, not Ash's wallpaper desktop. A generated `Terminal.url` there is only a file; it does not register or display a ChromeOS desktop icon.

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

Build both supported architectures by pushing a `native/` change or running the "Build CHOSDM Wayland client" workflow. The artifacts are separate (`desktopmod-icon-aarch64` and `desktopmod-icon-x86_64`). Builds are CI targets; they are not yet verified on hana-rev3 hardware.

The least invasive working alternatives today are the browser preview for drag/drop experimentation and ChromeOS's own launcher/shelf or Files shortcuts for actual app/file access. Chrome Apps are deprecated; see [Chrome's migration guidance](https://developer.chrome.com/docs/apps/migration/). Neither alternative adds icons to the wallpaper.

## Automated checks

```sh
sh ./test.sh
```

The harness uses a unique temporary directory, tests restoring pre-existing manifest/desktop files and preserving an unrelated file, then removes only its own test files.
