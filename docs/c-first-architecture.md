# CHOSDM C-First Architecture

**Status:** design proposal; not a deployable Ash integration. The stock ChromeOS host boundary described here does not currently exist.

## Mission and hard boundary

CHOSDM's core should be a modular C runtime, but it must not pretend that a C process can own Ash's root windows. Ash owns the wallpaper, shell containers, normal desk windows, and input routing. A C sidecar can own the desktop model and feature logic only after a first-party Ash host has created a supported integration point and started/authorized it.

The delivery constraint is existing stock ChromeOS: the required host integration must arrive through an official ChromeOS update or a supported platform API. An upstream Chromium change developed in a research build is acceptable as a prototype, but users must not be required to flash that build.

## Proposed system boundary

```mermaid
flowchart TB
  subgraph ChromeOS[Existing ChromeOS session]
    Ash[Ash shell and per-display roots]
    Host[First-party Ash Desktop Host\nC++ Views surface + C ABI adapter]
    AppSvc[Profile App Service\nregistry, icons, launch]
    Prefs[Profile preferences / persistent storage]
    Ash --> Host
    Host --> AppSvc
    Host --> Prefs
  end
  subgraph CHOSDM[C-first desktop runtime]
    Sup[C supervisor / module host]
    Grid[Grid and folder engine]
    Interact[Interaction state machine]
    Scene[Desktop scene and widget models]
    Persist[Layout serialization]
    Diag[Diagnostics and event router]
    Sup --> Grid
    Sup --> Interact
    Sup --> Scene
    Sup --> Persist
    Sup --> Diag
  end
  Host <-->|Versioned C ABI or authenticated local IPC| Sup
  Interact -->|item activated: App Service ID| Host
  Host -->|app metadata, icon pixels, display/session events| Scene
  Grid --> Persist
```

The Host is not an ordinary window. It must own a real Ash view/container above wallpaper and below normal desk windows, and must route input only for actual desktop targets. The diagram is conditional on that first-party host being added to ChromeOS; CHOSDM cannot install it into a stock image today.

## Ownership model

| Concern | Owner |
|---|---|
| Wallpaper, shell stacking, root/display lifecycle, hit testing and lock/session visibility | Ash first-party host |
| App IDs, installed state, names, icons and launch dispatch | Chrome profile App Service adapter |
| Positions, folders, selection, widgets and user policy | C desktop model |
| Rendering commands and low-level raster primitives | C renderer; Ash host composites/presents them |
| Durable per-user writes and migration | Host-provided profile storage adapter; C defines versioned records |
| Module restart, health and diagnostics | C supervisor, with Ash host responsible for restarting the top-level helper if enabled |

CHOSDM must never store shell commands as app identity. Persist stable App Service IDs and resolve them at runtime. A missing/disabled app stays a stale pin rather than being silently replaced.

## Module layout

The detailed API and message contracts are in [native module design](native-module-design.md). Initial modules are: supervisor/event router, desktop grid, interaction engine, scene/widget model, persistence serializer, ChromeOS bridge client, and diagnostics. Keep the existing browser preview and TypeScript state tests as the behavioral reference; do not make browser storage a runtime dependency.

## Existing code reuse

- Preserve the JSON v2 layout semantics and TypeScript state/drag tests.
- Keep `native/desktopmod-icon.c` as a protocol inventory and generic Wayland diagnostic. It currently creates an ordinary `xdg_toplevel` only in explicit preview/smoke modes; it is not the desktop renderer.
- Reuse Ash App List interaction patterns (focus, accessible names, icon loading, drag mechanics) without binding CHOSDM's desktop layout to App List's model.
- Reuse App Service for app metadata and launch only from the Chrome/profile-side adapter.

## Current feasibility gate

A fully C-controlled renderer outside Ash cannot meet the stacking and input requirement. The C runtime can be designed now, but native wallpaper functionality is blocked until ChromeOS ships an Ash-owned host/controller or an official, authorized desktop-surface API. This is a platform feature request, not a missing C library.
