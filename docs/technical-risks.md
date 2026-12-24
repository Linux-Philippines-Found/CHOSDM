# C-First Architecture: Technical Risks

## Hard blockers

| Risk | Severity | Evidence / impact | Mitigation or decision |
|---|---|---|---|
| No external desktop-layer role | **Blocker** | Ash's shell container list has no desktop icon container. Exo remote-shell maps `DEFAULT` to active desk and `OVERLAY` to system modal. No client role maps to wallpaper/below-app windows. | Requires a first-party Ash host or official platform API. Do not ship an ordinary window as a substitute. |
| No stock Ash plugin loader | **Blocker** | Public extension/WebUI APIs run in Chrome-owned contexts. No supported runtime mechanism loads arbitrary native C/Ash code into running Ash. | Propose upstream host and normal ChromeOS update delivery. A custom build is research only, not deployment. |
| C cannot call App Service directly | **Blocker for app catalog/launch** | `AppServiceProxyAsh` and `AppRegistryCache` are Chrome/profile C++ APIs. No public external C D-Bus/Mojo endpoint for all app publishers. | First-party Chrome-side adapter with narrow C ABI/IPC. Do not scrape internal files or invoke shell commands. |

## Security and integrity

- **Remote-shell overreach:** `zcr_remote_shell` includes sensitive window/system operations. Exo advertises it when `SecurityDelegate::CanAccessRemoteShell()` is true; current Chromium source returns true from the default Chrome delegate, so any process that can connect to that Wayland socket may see the globals. Other Exo servers, including Guest OS VM servers, use different policies and may deny them. This is a private/unstable protocol, and access still does not grant a wallpaper container. CHOSDM must not use system-modal, trusted-pinned, security-surface, pointer lock or always-on-top as a desktop workaround.
- **IPC attack surface:** a native helper handling icon IDs, display events and file intents must authenticate its peer, cap message/buffer sizes, validate versions and handle file grants as capabilities. No arbitrary exec, raw absolute path, or arbitrary shell-container identifier.
- **Profile isolation:** layout and app identities are per logged-in profile. Never use a global `/usr/local` manifest as authoritative multi-user state.
- **Lock/sign-in leakage:** desktop labels/widgets could expose personal data. Ash must hide the view before lock/sign-out and prove it is absent on login/secure UI.
- **Root/Developer Mode:** rootfs remount, binary patching or injection bypasses verified boot/update expectations and creates an unsupported security boundary. Not acceptable deployment mechanisms.

## Reliability and compatibility

- **ChromeOS protocol skew:** Aura/remote-shell is ChromeOS-specific and may vary by build, device policy and session. A global's presence does not promise stable semantics.
- **Display changes:** Exo outputs report geometry/mode/scale changes, but input only routes to surfaces. Ash owns display root creation and work-area/shelf coordination.
- **App lifecycle:** app readiness and icon updates are asynchronous; ARC/Guest OS availability varies. A pin may become unavailable. Reconcile from App Service, do not delete user layout automatically.
- **Session auto-start:** a `/usr/local` binary has no supported stock ChromeOS session-supervisor registration point. Crostini user services require a running VM; browser extension workers cannot provide native Ash surfaces.
- **Crash recovery:** C supervisor can restart modules, but only the Ash host can recreate the shell view and coordinate session transitions. Recovery is incomplete without that host.
- **Rendering performance:** per-frame IPC copies can be expensive. Prefer C scene/display-list messages and host Skia painting; measure before sharing raster buffers.
- **Widgets and privacy:** weather requires network consent; CPU/memory/network data requires a supported scope and may be restricted. Avoid high-frequency polling and sensitive lock-screen output.

## Build and maintenance

- **No ChromiumOS checkout in the current workspace:** only the prebuilt VM image exists; available disk is insufficient for a full ChromiumOS source/build tree. The repo can build/test C logic and run generic Weston only.
- **Native ABI:** the host C ABI must be versioned and compiled/tested with the ChromeOS host. Avoid dynamically loading arbitrary unsigned module binaries into Chrome.
- **Update survival:** a private protocol contract or Ash host implementation must be versioned with the OS. Ordinary Exo protocol client binaries cannot independently guarantee ABI compatibility.
- **Scope creep:** widgets, app discovery, folder views, and accessibility expand the Ash surface/attack surface. Prove one inert icon and then one App Service launch before adding functionality.

## Risk acceptance

The project may proceed with C core modules and the registry probe now. It must pause claims of native desktop support until a platform owner accepts and ships the host capability. A source build or VM-only prototype can validate platform code but does not satisfy installation on existing stock ChromeOS.
