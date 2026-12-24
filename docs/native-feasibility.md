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

## Existing-stock-ChromeOS re-evaluation

The mission is not met by any reviewed mechanism that can run on an ordinary ChromeOS installation. No stock-runtime extension point was found that lets an external process add a view, container, or desktop-icon role to Ash.

### Runtime extension-point classification

| Proposed approach | Existing stock ChromeOS | Developer Mode / root | Modifies existing binaries | Custom ChromeOS build | Classification |
|---|---|---|---|---|---|
| Chrome extension, PWA, kiosk app, or app window | Can run in supported Chrome contexts | No special access required for normal app windows | No | No | **Unsupported for desktop icons**; it is a normal browser/app window, not Ash-owned wallpaper UI |
| `chrome.wallpaper` extension API | Works for changing the wallpaper image | No | No | No | **Unsupported for icons**; source confirms it changes/persists wallpaper data, not shell containers or hit targets |
| Chrome app window / `chrome.windows` placement API | Can create and bound browser/app windows | No | No | No | **Unsupported for icons**; Ash remains compositor/window manager and controls placement |
| Standard or Aura/xdg-shell Wayland client | Ordinary Exo can create a normal surface | May expose private globals, permissions vary | No | No | **Unsupported for icons**; no desktop-icon container or wallpaper role |
| External service with D-Bus/Mojo | Some ChromeOS services accept narrowly scoped system requests | Some privileged services require permissions | No Ash bridge exists | Small Ash bridge would still require a platform build | **Unsupported today**; no existing App Service or desktop placement endpoint for an external daemon |
| Privileged WebUI / extension embedding Ash `views::Widget` | No public stock mechanism was found to host one in the desktop layer | Hypothetical source modifications would be needed | Likely yes for Ash/Chrome integration code | Required unless upstream accepts an API | **Unsupported/hypothetical**; WebView proves generic Views embedding, not desktop-layer authorization |
| Developer-mode rootfs remount plus Chrome/Ash binary patch | No | Required | Required | No if patching the exact downloaded image, but a matching build still needed | **Unsupported/unsafe**; binary and ABI coupling, security risk, update loss, no maintenance contract |
| `LD_PRELOAD`, process injection, or memory/byte patching | No | Required | Required | No matching custom build may be needed if patching exact binary, but exact code still must be designed | **Unsupported/unsafe**; interception of Chrome/Ash internals is not a supported plugin ABI |
| Downstream modification of Ash in a matching ChromiumOS build | No | Usually used to install/test the image | The release build replaces the OS's Ash/Chrome binaries | Required | **Not deployable for existing stock installations**; disallowed by CHOSDM's mission |
| Upstream first-party Ash desktop-icon feature/API | Would work on stock installations only after the image ships the feature | No if distributed as normal ChromeOS | No for users | Upstream platform change is required during development | **The smallest legitimate stock path**, but it does not exist today |

### Existing system services and extension boundaries

- App Service supplies per-profile app names, readiness, icons, and launch operations. It is profile/in-process infrastructure in Chrome/Ash; it is not an external desktop-placement API.
- The Chrome wallpaper extension API sends wallpaper settings through an Ash/Chrome Mojo boundary. It can change wallpaper content; it does not expose Ash shell containers or desktop icon hit targets.
- Exo consumes Wayland clients and creates compositor-managed windows. Its private Aura shell requests do not include a wallpaper/desktop-icon role.
- ChromeOS system D-Bus and `debugd` services do not provide a supported Ash-shell-container or App Service view insertion endpoint reviewed here.
- Chrome extensions run in a browser/extension security context. They cannot obtain parent authority over the Ash root windows or create a `RootWindowController` child.
- Public `views::Widget`, `WebView`, or `chrome.app.window` capabilities do not imply access to Ash's private shell container hierarchy.

### Developer Mode and writable system locations

Developer Mode may permit a user to modify the local system or disable normal verified-boot protections. It does not create a supported Ash extension mechanism.

- Root access or writable `/usr/local` is insufficient if Chrome/Ash itself still expects the signed rootfs and fixed binary layout.
- Remounting or disabling verified rootfs protections could permit replacing or patching Chrome/Ash binaries, but this breaks the platform security model and requires exact release/board matching.
- `/usr/local` can hold CHOSDM user-space tools but cannot add code into the already-running Chrome/Ash process in a supported or secure way.
- Replacing a shared library, launcher script, Chrome executable, or in-memory Ash state would need new ABI knowledge for every ChromeOS revision and could compromise sandbox, session, or enterprise behavior.
- ChromeOS updates can replace rootfs partitions or restore binaries. The feature must detect image/revision incompatibility and disable itself rather than silently relying on stale offsets or symbols.

These approaches are technically possible only as an invasive local experiment, not as a deployable stock-ChromeOS product. They would require Developer Mode/root, modify existing system binaries or process state, and are not resilient across ChromeOS updates.

### Update survival

No current runtime extension mechanism supports update survival:

- Ash container IDs, root ownership, window layout, App Service APIs, and Chrome binary internals can change by ChromeOS revision.
- A patched Chrome binary or injected library would be tied to exact hashes and build IDs. It could fail safely only with strict image-ID allowlists and a preflight compatibility check.
- ChromeOS stable-channel updates do not preserve third-party binary patches. Users could lose, corrupt, or disable CHOSDM after an update or recovery operation.
- A stock-safe release is therefore not a user-space package; it requires an official Ash desktop-icon API or a first-party feature delivered through ChromeOS updates.

## Smallest platform change needed

The smallest legitimate platform change is an Ash-owned desktop-icon subsystem, implemented upstream or in a platform branch, that exposes no arbitrary external desktop-surface authority.

A deployable design would add:

1. A first-party Ash container/view for desktop icons, owned and created per display root.
2. Explicit stacking and visibility rules below normal desk windows and above wallpaper, excluding lock/sign-in/secure UI.
3. Profile-scoped layout storage and App Service integration in the Chrome/Ash boundary.
4. App Service icon loading and launch operations, with readiness and app-removal observers.
5. Desktop interaction support: hit-testing, keyboard/accessibility, drag/drop, folders, context menus, desks, displays, and session transitions.
6. A narrow, platform-owned, versioned API only if a separately running CHOSDM process is genuinely required. It would not be exposed to arbitrary Wayland or extension clients.

Until such a feature is shipped by ChromeOS, the deployable result for existing stock installations is **not native wallpaper desktop icons**. The correct fallback is browser preview plus Launcher/Shelf/Files; neither is a substitute for the mandatory Ash-owned surface.
