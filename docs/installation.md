# CHOSDM installation and recovery

## What this installer provides

The installer deploys CHOSDM's user-space manifest, launcher, and watcher tools under:

```text
/usr/local/desktopmod
```

It does **not** add icons to the Ash wallpaper desktop, replace ChromeOS, install a system service, or modify ChromeOS system/boot files. A generated `Terminal.url` is a Files-app shortcut only; it is not an Ash desktop icon.

## Supported environments

- ChromeOS devices whose shell exposes `/etc/lsb-release`.
- `aarch64` / `arm64` and `x86_64` / `amd64`, when the matching versioned release archive exists.
- A writable `/usr/local/desktopmod` prefix (or an explicitly selected, writable prefix).
- Bash, curl, tar, `sha256sum`, core utilities, and `jq` for the installed manifest and launcher commands.

Ordinary Linux is detected and rejected by the installer. The browser preview remains usable on other platforms.

The installer reports ChromeOS version, CPU architecture, and Developer Mode status when `crossystem devsw_boot` is readable. Developer Mode detection is informational: the installer checks actual path permissions and does not assume all ChromeOS devices permit `/usr/local` writes. It never requests elevation automatically, disables rootfs verification, changes boot flags, or powerwashes a device. If the prefix is not writable, installation stops with an error.

## Install

The repository coordinates were read from this checkout's Git remote:

```sh
curl -fsSL https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/install.sh -o /tmp/chosdm-install.sh
bash /tmp/chosdm-install.sh
```

If the download fails, `curl -vI https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/install.sh` will show whether the VM can reach GitHub, resolve DNS, and validate TLS certificates.

To inspect the bootstrap script before running it:

```sh
curl -fsSLO https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/install.sh
less install.sh
bash install.sh
```

The installer resolves the latest stable GitHub release, selects the matching architecture archive, downloads only that archive and `SHA256SUMS`, verifies the SHA-256 digest, validates the archive's paths and file types, and stages the release before activation.

To install a specific published version, first download and inspect the script, then pass its release tag:

```sh
bash install.sh --version v1.2.3
```

Replace `v1.2.3` with a real release tag. `--dry-run` reports the detected platform, selected tag, architecture, and destination without changing installed files.

The first install creates a default configuration at `/usr/local/desktopmod/etc/folders.json` only if no configuration already exists. Upgrades keep that file and existing logs. Release files are placed in versioned directories and an atomic `current` symlink selects the active version. A repeated install is safe; re-running the installer updates to the latest release.

Useful commands after installation:

```sh
/usr/local/desktopmod/bin/desktopmod version
/usr/local/desktopmod/bin/desktopmod status
/usr/local/desktopmod/bin/desktopmod check
```

`desktopmod update` is not implemented; run the installer again to update. The launcher writes logs under `/usr/local/desktopmod/logs/` when used.

`desktopmod sync` is an explicit opt-in operation. It may create a `Terminal.url` under the ChromeOS Files app's `MyFiles/Desktop` directory. It will preserve an existing unmarked file. That shortcut is user data and is intentionally not removed by the installer or default uninstaller.

## Release asset layout

Tagged, tested GitHub releases publish:

```text
chosdm-vX.Y.Z-aarch64.tar.gz
chosdm-vX.Y.Z-x86_64.tar.gz
desktopmod-icon-vX.Y.Z-aarch64
desktopmod-icon-vX.Y.Z-x86_64
SHA256SUMS
```

The architecture-specific tarballs contain shell tools, the default manifest template, and release metadata. The standalone `desktopmod-icon` executables are diagnostic/ordinary-window preview clients; the installer does not download or install them. They are not native desktop icons and are not claimed to be runtime-tested on every ChromeOS image or board.

## Upgrade

Re-run the same latest-release command:

```sh
curl -fsSL https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/install.sh -o /tmp/chosdm-install.sh
bash /tmp/chosdm-install.sh
```

The previous versioned payload remains available until uninstallation. The installer does not overwrite existing user configuration, logs, unmanaged files, or symlinks. It rejects path collisions and immutable release tags whose downloaded contents do not match the already-installed digest.

Older installations created by the original rollback-based installer must first be handled by the current `reverse.sh`. That compatibility path removes/restores only the known old executable files and preserves configuration, logs, desktop shortcuts, and rollback backups; then rerun the installer.

## Uninstall

The uninstaller prints the owned paths and asks for confirmation through the terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/reverse.sh -o /tmp/chosdm-uninstall.sh
bash /tmp/chosdm-uninstall.sh
```

For manual review:

```sh
curl -fsSLO https://raw.githubusercontent.com/Linux-Philippines-Found/CHOSDM/main/reverse.sh
less reverse.sh
bash reverse.sh --dry-run
bash reverse.sh
```

Use `bash reverse.sh --yes` only after reviewing the dry-run listing. In non-interactive use, `--yes` is required. By default, removal deletes only paths listed in CHOSDM's validated ownership manifest: its release files and managed symlinks. Configuration, logs, unrelated files, old rollback backups, and Files-app shortcuts are preserved.

To explicitly remove the known configuration and log files too:

```sh
bash reverse.sh --dry-run --purge-data
bash reverse.sh --yes --purge-data
```

`--purge-data` removes only the named CHOSDM manifest/log files; unrelated files in those directories are retained. The uninstaller is safe to run again after successful removal.

The `desktopmod uninstall --dry-run` and `desktopmod uninstall --yes` commands call the same installed uninstaller. No automatic services or login hooks are installed by this release.

## Security and rollback behavior

- Downloads use HTTPS-only curl redirects and are verified against the versioned release's `SHA256SUMS` before extraction.
- The archive is restricted to fixed relative paths and regular files/directories; symlinks, special files, duplicates, and unexpected paths are rejected.
- Release files are staged under the install prefix. Upgrades create immutable versioned directories and atomically switch `current`; the previous active release stays in place if an ordinary install step fails.
- The ownership manifest records each packaged file, its release digest, and each managed symlink. The uninstaller validates every entry against a fixed allowlist and never trusts arbitrary absolute paths from the manifest.
- Configuration and logs are treated as user data. The installer does not replace them, and default removal leaves them in place.
- The installer does not run as root automatically or alter system verification settings.
- SHA-256 detects corruption or mismatched release assets, but it is not an independent publisher signature. The checksum and payload are both obtained from the same GitHub release.
- If an install is interrupted before activation, the prior active release remains selected. Marked partial staging/release paths can be reviewed or removed with `reverse.sh`; unrecognized paths are preserved.

If `desktopmod check` fails, inspect the exact missing/invalid path and:

```sh
/usr/local/desktopmod/bin/desktopmod status
ls -la /usr/local/desktopmod
```

If an upgrade cannot write `/usr/local`, do not disable rootfs verification or edit boot flags. Keep the existing active version and consult the device's supported developer/recovery process. A failure to install a user-space package does not imply that Ash integration is available.

## Testing and compatibility limits

Run isolated installer/uninstaller tests and the existing TypeScript checks with:

```sh
npm ci
sh ./test.sh
```

GitHub Actions also runs ShellCheck and cross-builds the diagnostic C client for aarch64 and x86_64 before publishing tag releases. Those compile targets do not certify a Chromebook model, system-library ABI, ChromeOS version, Wayland permissions, or real-device behavior. No release installs an Ash-owned desktop component; native wallpaper desktop icons remain unavailable until ChromiumOS/Ash itself is modified and tested.
