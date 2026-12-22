# CHOSDM

ChromeOS Desktop Mod provides a reversible `/usr/local/desktopmod` state and launcher layer plus a Wayland icon client.

## Layout

- `desktopmod/etc/folders.json` - source-of-truth manifest template
- `desktopmod/bin/desktopmod` - check, sync, status, and uninstall CLI
- `desktopmod/bin/desktopmod-open` - resolves an item id and launches its target
- `desktopmod/bin/desktopmod-watch` - consumes `logs/launch.queue`
- `native/desktopmod-icon.c` - aarch64 Wayland terminal icon client
- `.github/workflows/build-aarch64.yml` - builds the native client

## Install on ChromeOS

Run as a user with access to `/usr/local/desktopmod`:

```sh
sh ./install.sh
/usr/local/desktopmod/bin/desktopmod check
/usr/local/desktopmod/bin/desktopmod status
```

Start the queue watcher:

```sh
/usr/local/desktopmod/bin/desktopmod-watch
```

Test queue activation:

```sh
printf 'terminal\n' >/usr/local/desktopmod/logs/launch.queue
/usr/local/desktopmod/bin/desktopmod-open terminal
tail -n 20 /usr/local/desktopmod/logs/launcher.log
```

Set `DESKTOPMOD_LAUNCH_CMD` to supply the host-specific ChromeOS launch hook. The target is passed as `$1`:

```sh
DESKTOPMOD_LAUNCH_CMD='my-launcher "$1"' /usr/local/desktopmod/bin/desktopmod-open terminal
```

If no custom hook is set, `desktopmod-open` falls back to `xdg-open`.

## Build the Wayland icon

Push a change to `native/` or run the "Build CHOSDM icon for aarch64" workflow manually. Download `desktopmod-icon-aarch64`, verify and install it:

```sh
sha256sum -c desktopmod-icon.sha256
install -m 0755 desktopmod-icon /usr/local/desktopmod/bin/desktopmod-icon
```

Run it with the Wayland socket:

```sh
XDG_RUNTIME_DIR=/run/chrome WAYLAND_DISPLAY=wayland-0 \
  /usr/local/desktopmod/bin/desktopmod-icon
```

## Uninstall

```sh
/usr/local/desktopmod/bin/desktopmod uninstall --yes
```

## Test and reverse

The repository includes isolated, reversible test scripts:

```sh
sh ./install.sh --test
sh ./test.sh
sh ./reverse.sh --test --yes
```

`install.sh --test` uses only `/tmp/chosdm-test`; `reverse.sh --test --yes`
removes that test installation and desktop directory.
