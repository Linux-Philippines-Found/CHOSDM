# CHOSDM headless Wayland testing

This test compiles the diagnostic C client and exercises it against Weston’s
headless backend. It is a generic Wayland protocol smoke test; it does not
implement or verify Ash wallpaper-level desktop surfaces.

## What each test level proves

1. **Native client compilation** checks that the C source and generated
   `xdg-shell` protocol bindings compile and link against the installed
   Wayland client libraries for the build host.
2. **Generic Wayland compositor testing** starts Weston headlessly and checks
   registry discovery, xdg-toplevel configuration, shared-memory buffer
   creation/commit, available pointer capability registration, client-side
   disconnect, and compositor-disconnect handling when pointer input exists.
3. **Actual ChromeOS Ash integration** is not covered. Weston does not model
   Ash’s wallpaper layer, Exo surface policy, ChromeOS permissions, system
   window stacking, App Service, or ChromeOS launch behavior. Passing this test
   must not be presented as native desktop icon support.

The test checks pointer-seat capability and the client's pointer listener setup.
The Weston headless backend may expose no pointer. In that case input capability
is reported as unavailable and the preview/disconnect test that requires it is
skipped. The workflow does not inject synthetic pointer button events.

## Run locally

Install the equivalent packages for your Linux distribution:

- Weston with its headless backend.
- `wayland-scanner` (`libwayland-bin` on Ubuntu).
- Wayland client development headers and `pkg-config`.
- `wayland-protocols`, including the stable `xdg-shell` XML.
- `make`, a C compiler, `timeout`, and basic shell utilities.

On Ubuntu 24.04:

```sh
sudo apt-get update
sudo apt-get install -y \
  build-essential libwayland-bin libwayland-dev pkg-config \
  wayland-protocols weston
bash tests/wayland-headless.sh
```

The script builds in a temporary directory, creates a private mode-0700 runtime
directory, starts Weston with a unique socket name, waits for the socket, and
uses bounded timeouts for client operations. It terminates the specific Weston
and client process IDs it starts and removes its temporary runtime/build files
on success or failure.

For CI-like retained diagnostics:

```sh
CHOSDM_WAYLAND_ARTIFACTS="$PWD/wayland-diagnostics" \
  bash tests/wayland-headless.sh
```

On failure, the script prints Weston and client logs. When the artifacts
directory is set, the log files are retained there. The GitHub Actions workflow
uploads those logs on failure.

## CI

`.github/workflows/wayland-headless.yml` runs separately from the ChromeOS
installer and release workflow on pull requests, pushes to `main`, and manual
dispatch. It installs the Wayland development tools, builds the native client,
starts Weston headlessly, runs the probe and smoke checks, and uploads
diagnostics if a test fails.

The native client’s `--smoke-test` option creates an ordinary `xdg_toplevel`,
waits for its configure event, creates and commits a shared-memory buffer, then
disconnects and exits. It is intended for compositor testing and is not an
Ash desktop surface.
