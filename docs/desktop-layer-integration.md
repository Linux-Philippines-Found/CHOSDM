# Desktop-Layer Integration

## Required semantics

A CHOSDM desktop surface must be a shell-owned child/layer with all of these properties:

1. It is rendered above the wallpaper and below normal application windows.
2. Ash creates/destroys it with the user's display roots and session.
3. Ash hit-tests icon bounds and routes events to icons only when the desktop is exposed.
4. Normal windows, overview, shelf, lock screen, sign-in, system modal surfaces, and secure UI retain their existing priority.
5. It does not depend on a hidden full-screen app window, an Electron process, browser tab, or Crostini VM.

A small normal `xdg_toplevel` fails requirement 1 and input/routing behavior. Making it transparent, borderless, shaped, fullscreen, always-on-top, or sticky does not change its Ash container ownership.

## Current source-backed container model

Ash's `RootWindowController` owns per-display root state and creates shell containers. `ShellWindowId` has wallpaper, desk, app-list/home-screen, system UI, lock-screen, shelf, and modal containers. The reviewed source has no desktop-icon container or external desktop-surface role. `WallpaperWidgetController` owns/reparents wallpaper; it is not an icon host.

Reference anchors:

- [`RootWindowController::CreateContainers`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc)
- [`ShellWindowId`](https://chromium.googlesource.com/chromium/src/+/main/ash/public/cpp/shell_window_ids.h)
- [`WallpaperWidgetController`](https://chromium.googlesource.com/chromium/src/+/main/ash/wallpaper/views/wallpaper_widget_controller.h)
- Existing proposed lifecycle in [Ash source integration points](ash-source-integration.md)

## Lesser-known interface assessment

| Mechanism | What it actually controls | Desktop-layer fit |
|---|---|---|
| `zaura_shell` / `zaura_toplevel` | ChromeOS-specific operations on a toplevel, including bounds requests and z-order values: normal, floating window, floating UI, security surface | No below-window wallpaper role. `security_surface` is protected high-priority UI, not a desktop surface. |
| `zcr_remote_shell_v1/v2` | Private client-controlled surface roles with bounds/workspace/display events. Exo's README describes the protocol as ARC++-specific; a delegate policy result alone does not prove advertisement on a generic user socket. | If exposed, `DEFAULT` routes to active desk and `OVERLAY` to system-modal. Neither maps to wallpaper. Availability to an external C process on the target is untested. |
| `zcr_remote_shell` window type `SYSTEM_UI` | Current implementation marks a window hidden in overview and adjusts its visibility animation | It does not parent the surface into wallpaper or a desktop-icons container. |
| Chrome extensions / system WebUI | Chrome-owned web content and browser/application windows | No general extension point for creating an Ash root child at desktop z-order. Internal Chrome WebUI is not an arbitrary external native plugin loader. |
| D-Bus, Mojo, `/usr/local`, Developer Mode | Calls to services that explicitly export/authorize an API; ordinary user-space binary execution | No current shell-container/App Service interface. Writable system locations do not confer Ash object ownership. |

The private remote-shell deserves a real runtime probe because `CanAccessRemoteShell()` is only one server-side policy gate. Current Exo documentation calls remote-shell an ARC++-specific protocol; do not infer generic socket advertisement from the default Chrome delegate's return value. The probe in `native/desktopmod-icon.c --probe` reports globals if present and does not create a surface. The per-VM Guest OS server uses a stricter delegate in reviewed source. Neither availability nor a successful bind adds a wallpaper role.

## Classification

1. **Existing supported:** standard Wayland toplevels, output/seat/data-device protocols, Chrome extension app/window APIs, and narrow system services. None provides desktop-layer parenting.
2. **Existing restricted/private:** Aura shell and remote-shell protocols. They provide useful window management to clients admitted by the socket and server policy, but not desktop-layer placement.
3. **Experimental/undocumented:** using remote-shell details or undocumented system D-Bus calls. Version- and delegate-dependent; source mapping still has no wallpaper target. Not a deployment architecture.
4. **Requires ChromeOS platform modification:** add a dedicated Ash view/container and profile adapter, or extend Exo with an authenticated `desktop_surface` role. This can later ship to existing devices by normal ChromeOS update; users should not flash images.
5. **Theoretical/unsafe:** injecting into Chrome, patching in-memory state, replacing libraries, or interpreting a normal surface as a shell layer. Not stable, supportable, or update-safe.

## Smallest legitimate host change

The lowest-risk boundary is a first-party Ash desktop host, not a general new Exo surface capability:

```mermaid
flowchart LR
  Wallpaper[Wallpaper container]
  Icons[Dedicated Ash desktop-icons container]
  Desks[Desk application containers]
  Shelf[Shelf and system UI]
  Wallpaper --> Icons --> Desks --> Shelf
```

Proposed responsibilities:

- Add an explicit per-root `DesktopIconsController` owned by `RootWindowController` or a suitable Ash controller that observes root creation/removal.
- Create a dedicated container between wallpaper and normal desk windows. Do not overload the wallpaper widget or active desk app window container.
- Hide/detach the user's desktop view on lock, sign-in, profile switch, shutdown, and any secure-session state. Test overview, desks, shelf, multiple displays, scaling and hotplug.
- Keep blank desktop space event-transparent. Icon children own hit targets, focus, accessible names and context menus.
- Provide a Chrome/profile-side model adapter for App Service and a C module adapter for the C-owned layout engine.
- Ship the feature from ChromeOS/Ash through a normal supported update. There is no existing runtime extension point to install this host from `/usr/local`.

An optional future Exo API should expose typed desktop items/actions, not let arbitrary external surfaces choose any Ash container. Exo/Lacros protocol version skew, authorization, profile ownership, z-order, lock behavior and abuse prevention would all need explicit contracts.

## Renderer decision

Use Ash Views/Skia for the actual host surface and hit testing. Let C own the scene model, layout, widget logic and a compact render/display-list representation. A thin C++ host adapter translates that representation to Ash painting and returns events. This keeps ChromeOS responsible for the actual layer and avoids embedding an opaque full-screen WebView that captures blank-space input.

Retain the browser renderer only as a preview. The current native Wayland C client remains a diagnostic. Its shared-memory rendering demonstrates pixel buffers, not Ash wallpaper placement.

## Acceptance gates

Before claiming wallpaper integration, demonstrate in an official Ash test build and then a stock-delivered feature:

- Normal app windows cover icons.
- Icons do not cover wallpaper context actions, shelf, overview, lock/sign-in, modal, or secure UI.
- Clicking blank desktop is routed as before; click/focus/keyboard on an icon works.
- One Terminal app resolves via App Service and launches via profile App Service.
- Multi-display placement, scale/rotation changes, desk policy, and hotplug work.
- Lock/unlock, logout/login, Ash restart, crash recovery and update preserve/hide state correctly.
- A C sidecar cannot place arbitrary surfaces or invoke shell commands through the host bridge.
