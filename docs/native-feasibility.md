# CHOSDM native desktop icon feasibility

**Reviewed:** 2026-12-22  
**Scope:** Native icons on the existing ChromeOS Ash wallpaper desktop, not a replacement shell or an app window.

## Conclusion

The current public ChromeOS/Wayland interfaces reviewed do not let an external process register a surface in Ash's wallpaper/desktop layer. They let a client create compositor-managed windows and request some window properties. A Wayland connection, a borderless window, an Electron window, or a file in `MyFiles/Desktop` does not provide desktop-icon semantics.

For icons that really sit on the wallpaper beneath ordinary app windows, an Ash/ChromeOS platform change is needed unless Google adds a supported desktop-surface API. The least invasive *native* design is an Ash-owned desktop-icons UI, integrated with Ash's desk, display, input, and persistence systems. Extending Exo with a new external desktop-surface protocol is possible only as part of a platform change and adds a larger compatibility and security contract.

This conclusion is based on current Chromium `main` source and public documentation checked on the date above. It is not a test of the target ChromeOS image; its Exo protocol globals, permissions, and behavior must be checked on that exact build before implementation claims.

## Architecture and evidence

### Ash owns desktop and window placement

Ash's [shell window IDs](https://chromium.googlesource.com/chromium/src/+/main/ash/public/cpp/shell_window_ids.h) distinguish a wallpaper container, per-desk containers for ordinary top-level windows, an app-list container, a home-screen container, and system UI containers. The current public list has no desktop-icon container or third-party surface role. Ash's [window-manager overview](https://chromium.googlesource.com/chromium/src/+/main/ash/wm/README.md) describes app windows as managed windows parented to switchable containers; desks control which windows are visible.

This does not mean Ash could not be changed to show icons. It means an external client is not given the same authority as Ash to choose an arbitrary shell container or stack below normal windows. A native feature needs Ash-side ownership of its view/layer and its ordering relative to wallpaper, desk windows, shelf, overview, lock screen, and other system UI.

### Exo/Wayland clients get window roles, not desktop-layer registration

[Exo's README](https://chromium.googlesource.com/chromium/src/+/main/components/exo/README.md) describes Exo as a display server on top of Aura Shell and identifies ARC++ and Crostini as its current clients. The [Exo Wayland README](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/README.md) maps `wl_surface` to `zaura_surface`, `xdg_toplevel` to `zaura_toplevel`, and `xdg_popup` to `zaura_popup`. It also says Ash and Lacros clients can be version-skewed, so protocol changes require careful, atomic versioning.

The standard [xdg-shell protocol](https://wayland.app/protocols/xdg-shell) assigns roles such as `xdg_toplevel` and `xdg_popup`. Its phrase “desktop-style surfaces” means windows managed by a desktop compositor; it is not a role for icons attached to the wallpaper.

The Chrome-specific [Aura shell protocol](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/protocol/aura-shell.xml) adds window-management requests, not a desktop icon role:

- `set_window_bounds` and `set_origin` ask for a window position. The protocol explicitly permits the compositor to ignore or adjust those requests.
- `set_z_order` offers `normal`, `floating_window`, `floating_ui_element`, and `security_surface`. None means “on the wallpaper beneath app windows”; `security_surface` is explicitly a protected, high-priority surface, not a workaround for desktop icons.
- Other requests cover window state, desks, persistence, snapping, and related behavior. They do not let a client select Ash's wallpaper container.

Thus, connecting to the Wayland socket can establish IPC and create a normal surface if that ChromeOS session permits it. It does not grant arbitrary Ash-layer access, exact placement, or the right to create a desktop surface. Protocol availability and permissions still vary by ChromeOS version.

The repository's [native Makefile](../native/Makefile) generates only the standard xdg-shell client protocol. The [native client](../native/desktopmod-icon.c) creates an `xdg_toplevel` for its explicit window-preview mode; it does not bind an Ash desktop role. Even adding client-side Aura protocol bindings would not help without a corresponding server-side Ash/Exo feature.

### Supported customization APIs

The public [Chrome Extensions API catalog](https://developer.chrome.com/docs/extensions/reference/api/) contains no documented API for creating or stacking a surface in Ash's wallpaper layer. The [windows API](https://developer.chrome.com/docs/extensions/reference/api/windows) operates on browser windows; the [desktopCapture API](https://developer.chrome.com/docs/extensions/reference/api/desktopCapture) captures screens, windows, or tabs. Neither is a shell-extension interface.

I found no supported third-party Ash plug-in point for adding arbitrary shell containers or wallpaper-layer views. An extension, PWA, or Chrome app can provide its own app/window experience, but that is not equivalent to injecting UI into Ash. A literal in-process Ash extension would need a platform-owned extension point; absent one, the implementation is an Ash source change.

ChromeOS's supported Linux environment is for running Linux development tools and apps ([Google's setup guide](https://support.google.com/chromebook/answer/9145439?hl=en)). Crostini apps can be surfaced through ChromeOS app infrastructure, but that integration is not a wallpaper desktop. Likewise, `MyFiles/Desktop` is a Files-app directory; a `.url` file there is not registered as an Ash desktop icon.

### Reusable ChromeOS components

The strongest reuse point is [App Service](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/README.md). It provides an app registry, icon loading, and app launching across publishers such as built-in apps, extensions, Android, and Crostini. Its consumers include Launcher and Shelf. This can supply icon/name/state/launch behavior to an Ash implementation, but it does not render wallpaper icons or persist their desktop positions; the README explicitly treats icon ordering as a consumer-specific responsibility.

ChromeOS Launcher/Shelf and the Files app are supported ways to reach apps and files today. Reusing them is low risk and low maintenance, but does not meet the wallpaper-icon requirement. Crostini's app publishing is similarly reusable for app discovery and launch, not for desktop placement.

## Approach comparison

| Approach | Native wallpaper icons? | Maintenance and compatibility |
|---|---|---|
| ChromeOS Launcher/Shelf or Files | No. Supported alternatives only. | Lowest cost; follows supported ChromeOS behavior and updates. Best fallback if the wallpaper requirement is relaxed. |
| Browser preview, extension/PWA, or Electron window | No. These are app/browser windows. | Low to moderate initial cost, but cannot provide the requested stacking/input semantics. Window positioning and session behavior remain compositor-controlled. |
| Standalone Wayland overlay / borderless `xdg_toplevel` | No. Still a normal window; may cover wallpaper and intercept input. | Moderate implementation cost, fragile across displays/desks/window management, and not a supported route to desktop placement. Not recommended as a substitute. |
| Add a new Exo desktop-surface protocol and Ash support | Potentially, after a platform change. | Highest cross-process/API cost: define roles, stacking, input, ownership, authorization, lifecycle, multi-display/desk semantics, and versioning. Ash/Lacros protocol skew makes compatibility a continuing obligation. |
| Ash-owned desktop-icons UI | Yes; best fit for the requirement. | High platform engineering and release cost, but avoids exposing arbitrary desktop-layer access to external clients. Uses Ash's input, accessibility, desk/display and profile systems directly. |
| Replace the shell or run a custom kiosk session | Could show icons, but replaces or constrains the normal environment. | High operational impact and contrary to preserving the existing Ash desktop, shelf, and system UI. Not suitable for CHOSDM's objective. |

## Recommendation

If native wallpaper icons remain mandatory, stop treating the standalone Wayland client as the implementation path. Prototype the feature as an Ash-owned view/layer with a deliberately chosen scope (per desk or shared across desks), and use App Service for app metadata, icons, and launching. Store icon positions in a per-user ChromeOS profile preference. Keep file-drop permissions and file shortcut behavior explicit.

Only add an Exo protocol if there is a concrete need for a separately running client that cannot be met inside Ash. That protocol would need server-side enforcement and a versioned contract; client-side generated bindings alone cannot create capability.

An Ash change must be built and tested as part of the platform. The [ChromiumOS Developer Guide](https://www.chromium.org/chromium-os/developer-library/guides/development/developer-guide/) covers obtaining source, building, installing, and testing ChromiumOS. Expect ongoing rebases/rebuilds across ChromeOS releases and validation for target boards, multi-display, desks, tablet mode, overview, shelf/work area, accessibility, lock/session transitions, persistence, and input. This repository cannot validate those behaviors without an appropriate ChromeOS build and device.

**Bottom line:** external window clients and current supported extension interfaces do not meet the native desktop-icon requirement. A focused Ash/ChromeOS platform implementation is feasible in principle, but it is a platform fork/change—not an installable overlay—and its compatibility and release costs must be accepted.
