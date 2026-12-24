# CHOSDM Ash source integration points

**Scope:** Identify source-backed integration points for genuine icons on the existing Ash wallpaper desktop. This is a source review, not an implementation or a claim that the proposed component has been built.

**Source version:** Original review links target Chromium `main`. Follow-up target pin: Chrome 137.0.7151.137 corresponds to public Chromium tag commit `592377329b52f255d5f7fc6be8e4141bee793413` ([tag](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137)). The physical target is ChromeOS 16267.66.0 on hana-rev3; the public Chrome tag is a close browser-source pin, not verified as the exact platform buildspec. R144 VM and current `main` are separate references. See [communication bridge exact enforcement trace](chromeos-communication-bridge.md#exact-enforcement-boundary-and-call-path).

## Conclusion

Ash already owns the relevant layers and per-display lifecycle, but the reviewed source has no desktop-icon controller, desktop-icon container, or external API for inserting a view into those layers. The narrowest native approach is an Ash-owned view/controller, with an explicit container and stacking policy, created and destroyed with each display root. Use App Service for app metadata and launch operations, and keep CHOSDM's layout data separate from that app registry.

The source facts below are distinguished from proposed CHOSDM changes. Nothing in this report establishes that a normal Wayland client, browser page, Electron window, or Chrome extension can become an Ash wallpaper-layer component.

## Verified source points

| Source and symbol | What it currently does | What CHOSDM would add |
|---|---|---|
| [`ash/root_window_controller.h`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.h#89) — `RootWindowController` | Represents a root/display and owns per-root controllers, including `WallpaperWidgetController` and the shelf. It exposes [`GetContainer()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.h#186) and has [`Shutdown()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.h#208), `Init()`, and child-window cleanup paths. | Add ownership of a per-root desktop-icons view/controller, but keep profile/App Service access outside this low-level Ash class. Inject a model/delegate across the existing Ash/Chrome boundary. Handle display removal and root shutdown explicitly. |
| [`ash/root_window_controller.cc`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#1008) — `Init()`, [`InitLayoutManagers()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#1061), [`CreateContainers()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#1111) | `Init()` sets up the root, targeter, layout managers, wallpaper, and desk notification. `InitLayoutManagers()` calls `CreateContainers()` and constructs the shelf. `CreateContainers()` creates the wallpaper, non-lock-screen, desk, app-list, shelf, and other system containers. [`GetContainer()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#672) looks up a child by ID; [`CreateContainer()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#1397) initializes, parents, shows, and registers a container. | Introduce a dedicated container ID and a desktop-icons controller once its container exists. Define and test exact stacking relative to wallpaper, desk windows, app-list, shelf, overview, and lock-screen surfaces; do not rely on an assumed child-creation order. |
| [`ash/public/cpp/shell_window_ids.h`](https://chromium.googlesource.com/chromium/src/+/main/ash/public/cpp/shell_window_ids.h#61) — shell window IDs | Defines the wallpaper, desk, app-list, home-screen, shelf, lock-screen, and other system containers. The reviewed list has no desktop-icon ID. | Add a first-party Ash container ID if the implementation uses a separate layer. This is an upstream platform change, not a CHOSDM runtime setting. |
| [`ash/wallpaper/views/wallpaper_widget_controller.h`](https://chromium.googlesource.com/chromium/src/+/main/ash/wallpaper/views/wallpaper_widget_controller.h#55) — `WallpaperWidgetController` | Owns the wallpaper `views::Widget`, initializes it, observes display changes, and can reparent it between wallpaper and lock-screen containers. `RootWindowController` resets it on shutdown. | Do not repurpose this controller or wallpaper widget for icons. Add a sibling Ash-owned component so wallpaper rendering, animation, and lock-screen reparenting retain their existing responsibilities. |
| [`ash/wallpaper/views/wallpaper_view.cc`](https://chromium.googlesource.com/chromium/src/+/main/ash/wallpaper/views/wallpaper_view.cc#142) — `WallpaperView` and `CreateWallpaperWidget()` | `WallpaperView` paints wallpaper and handles wallpaper mouse/context-menu behavior. The wallpaper widget is parented to the wallpaper or lock-screen wallpaper container; its layout stacks it at the bottom. | Treat it as background behavior only. Putting icon hit targets in this view would couple icon lifecycle and input to wallpaper/lock behavior. Add a separate hit-testable view in the proposed icon layer. |
| [`ash/root_window_controller.cc`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#347) — `RootWindowTargeter` | The root's `WindowTargeter` constrains certain located events to root bounds, then delegates normal target selection. It is not an icon event handler or a drag/reorder controller. | Use normal Aura/Views targeting for icon bounds. Avoid a full-screen event-capturing layer: blank desktop input should continue to reach existing wallpaper behavior, while clicks on icons target the icon views. Validate this with event-routing tests. |
| [`ash/drag_drop/drag_drop_controller.h`](https://chromium.googlesource.com/chromium/src/+/main/ash/drag_drop/drag_drop_controller.h#42) — `DragDropController` | Implements `aura::client::DragDropClient` and receives key, mouse, touch, and gesture events for platform drag-and-drop sessions. Its [`StartDragAndDrop()`](https://chromium.googlesource.com/chromium/src/+/main/ash/drag_drop/drag_drop_controller.h#72) uses `ui::OSExchangeData`. | Reuse the platform drag session/data-transfer path for permitted file drops. CHOSDM still needs its own icon movement, grid/placement rules, drop validation, persistence, and file-shortcut policy. |
| [`ash/app_list/views/app_list_item_view.cc`](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/app_list_item_view.cc#491) — `AppListItemView` | Demonstrates app-icon button input, an [App List-specific context-menu request](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/app_list_item_view.cc#1236), [mouse drag initiation](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/app_list_item_view.cc#1286), touch drag, and app-specific drag data. The view is constructed with an App List grid delegate and model item. | Use as interaction/accessibility prior art, not as a drop-in desktop icon. A desktop view needs its own delegate, context-menu actions, drag payload, item identity, and layout persistence. |
| [`ash/app_list/views/apps_grid_view.cc`](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/apps_grid_view.cc#933) — `AppsGridView` | Negotiates App List item formats, validates App List model items, updates its launcher grid during a drag, and completes via its [own drop callback](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/apps_grid_view.cc#1046). | Reuse only mechanics that fit. Its model validation, grid reorder, folder behavior, and drop callback are launcher semantics; they do not implement desktop placement or file drops. |
| [`components/services/app_service/public/cpp/app_registry_cache.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_registry_cache.h#50), [`app_update.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_update.h), and [App Service architecture](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/README.md) | App Service maintains app state and notifies in-process observers with `AppUpdate`; the cache supports enumeration and observation. The architecture is a profile-scoped consumer/publisher service, not a desktop-placement system. | Use App Service as the source for app IDs, names, readiness, icons, and changes. Persist CHOSDM's pin/position/folder data separately. Keep the Ash view dependent on an Ash-facing model/delegate rather than directly pulling browser `Profile` dependencies into low-level Ash code. |
| [`chrome/browser/apps/app_service/app_service_proxy_base.h`](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/apps/app_service/app_service_proxy_base.h) and [`app_service_proxy_ash.h`](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/apps/app_service/app_service_proxy_ash.h) | The Chrome-side proxy provides profile-aware icon loading and app launch operations through App Service. This is an in-process Chrome/Ash integration, not an API exposed to CHOSDM's current external client. | Bridge app data and launch requests through the appropriate Chrome/Ash integration layer. Do not invent a public external service API or persist shell commands as app identities. |

### Container placement and stacking

**Verified:** `CreateContainers()` creates a wallpaper container and a non-lock-screen container, then places desk and other normal UI containers in the non-lock-screen hierarchy. The wallpaper container has a dedicated wallpaper widget and lock-screen reparent behavior. Existing IDs cover wallpaper, desks, app list, and shelf, but not desktop icons.

**Proposed:** Add a dedicated icon container in the non-lock-screen visual hierarchy, with an explicitly tested stack position above wallpaper and below ordinary windows. Give it screen-coordinate behavior and bounds suitable for each root, following the surrounding containers where appropriate. Do not parent icons into the wallpaper widget or a desk window container simply because those are nearby:

- The wallpaper widget is deliberately bottom-stacked and participates in lock-screen wallpaper handling.
- Normal desk containers represent app windows and are switched/managed by desk controllers.
- The shelf and shelf bubbles are system UI with their own layout and hit-testing rules.
- A desktop-icon layer must not cover lock UI or intercept unrelated input.

The source establishes the available containers and their creation points, but it does not prove that a proposed new container automatically receives the desired stacking, lock-screen visibility, overview behavior, or accessibility behavior. Those are implementation requirements and must be tested on the target Chromium revision.

## Input, drag, and drop

1. **Icon click and keyboard activation:** implement an Ash `views::View`/button-style item with focus, accessible name, activation, and a model delegate. App List item views are useful examples, but their delegates are launcher-specific.
2. **Repositioning an existing icon:** use a local pointer/touch drag interaction to update CHOSDM's layout model. Do not route a local move through App List's model-specific `AppsGridView` drop callback.
3. **Dropping an external file:** use Ash's drag/drop data-transfer mechanisms and inspect accepted data formats. Validate file identity, permissions, and shortcut policy before saving anything; a drop does not itself grant durable access to arbitrary file paths.
4. **Blank desktop input:** keep the icon layer non-intercepting outside actual icon/drop targets. Preserve `WallpaperView`'s existing blank-area behavior and separately test shelf, overview, lock screen, and multi-display event routing.
5. **Persistence:** save position/folder changes through a user-profile-backed layout model, not through the App List's item positions. Define whether layout is shared across desks or desk-specific before choosing the model and container scope.

The Ash drag controller supplies platform drag transport and event handling. It does not provide CHOSDM's desktop grid, clipping/placement policy, folder rules, or persistence.

## Lifecycle and ownership proposal

The source-backed lifecycle anchor is `RootWindowController`: [`CreateForPrimaryDisplay()` and `CreateForSecondaryDisplay()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#522) create a controller for each root; it calls `Init()` for each root, owns root-local UI controllers, and enters [`Shutdown()`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc#693) when a root is removed. `Init()` calls `InitLayoutManagers()` before initializing wallpaper and notifying the desks controller that the root was added.

Recommended separation:

- **Profile-level model/controller (Chrome integration):** loads and saves the user's CHOSDM layout, observes App Service updates, resolves names/icons, and dispatches launch requests. It must not be duplicated as independent persistent state for every monitor.
- **Per-root desktop view/controller (Ash):** owns the root-specific widget/view, coordinates, hit targets, and display bounds. It observes the shared model and updates for display metrics and relevant session state.
- **Creation:** after the new container is available during root initialization; do not create an icon widget in the wallpaper controller.
- **Update:** on layout, App Service, and display changes; re-evaluate clipping and shelf/work-area bounds when display geometry changes.
- **Destruction:** tear down the root-local icon view/controller before root child windows/containers are destroyed. On root migration or display removal, avoid accidentally moving a stale icon widget as if it were an app window.
- **Lock/session transitions:** explicitly hide or detach user icons while locked and restore them after unlock; do not assume the wallpaper widget's reparent operation handles a separate icon layer.

These are design recommendations, not existing `DesktopIconsController` APIs. The precise owner and observer ordering need to be implemented against the selected Chromium revision and covered by lifecycle tests.

## Reuse limits and CHOSDM TypeScript

The existing [`DesktopWorkspace`](../TypeScript/desktopWorkspace.ts) is a DOM workspace: it accepts `HTMLElement` containers, a `StorageIO` adapter, browser-oriented activation callbacks, and a browser renderer/folder drawer. It cannot be attached directly to an Aura container or call the profile-scoped App Service proxy.

The least-complex native path is to preserve its JSON item/layout semantics and browser preview, then implement the native view, event handling, App Service delegate, and profile-backed persistence in the Ash/Chrome integration. If retaining TypeScript at runtime is mandatory, an Ash-owned WebUI/Views embedding plus a privileged, versioned bridge would need separate feasibility work; the current workspace is not that bridge, and no supported third-party Ash extension API was identified.

The current native Wayland client likewise only has standard `xdg-shell` behavior and an explicitly ordinary-window preview; it has no path to `RootWindowController` or shell containers. See the [native feasibility report](native-feasibility.md) and [Ash integration roadmap](ash-integration-roadmap.md).

## External-client enforcement boundary (targeted follow-up)

**Verified against public Chrome 137 source tag, subject to the buildspec caveat above:** Exo does not use a blanket “external clients may not create surfaces” check. Socket permissions decide who can connect; the server's `SecurityDelegate` decides whether private globals such as remote-shell are advertised; protocol role handlers decide what an accepted surface can become. Exo's role assignment prevents a surface from acquiring conflicting roles. `xdg-shell` assigns an ordinary toplevel role; remote-shell V1/V2 maps only its defined container enum to active-desk or system-modal. Ash then owns the Aura parent/container and input target tree. No client request selects arbitrary Ash container IDs or installs a child into `RootWindowController`.

**Inferred from the source ownership boundary:** the decisive blocker is not one authorization check that rejects a “desktop icon” request. That request does not exist. A client can be authorized to connect and still lack the protocol operation and Ash registration authority needed for wallpaper-level stacking. Adding a new Exo enum alone would not be sufficient unless Ash also owns and authorizes the target container, session lifecycle, and input policy.

**Untested on hana-rev3:** runtime socket permissions, remote-shell global advertisement and request behavior, exact ChromeOS platform patches/buildspec, and any installed system-extension or policy-specific service registration. The target's Chrome version identifies the public source tag but does not alone prove the full ChromeOS manifest revision. Do not transfer the R144 VM or current-main runtime result to hana.

**Existing integration candidates:** Native Messaging can launch/communicate with a native host from an authorized Chrome extension; App Service and Ash Mojo are Chrome/profile-owned; session D-Bus is lifecycle-oriented; system extensions are registered APIs; accessibility integration provides assistive/settings capabilities. No reviewed candidate accepts registration of an Ash-owned wallpaper child. These paths could supply data or launch operations after an Ash component exists, not the component's root parenting.

**Smallest missing capability:** a stock-delivered Ash-owned registration/host boundary for a persistent desktop view with per-root lifecycle, explicit wallpaper-to-app stacking, blank-area pass-through, and icon-targeted input. The host may keep all functionality in Ash, or expose a narrow bridge to a C runtime. C-first remains optional; the current source does not demonstrate that an external process is required.

**Strongest stock-compatible hypothesis:** an extension plus Native Messaging host may be usable for optional model/app IPC if policy and host registration allow it. It is not a desktop integration hypothesis. The falsifier is a read-only, non-root inventory on hana of installed/authorized extension and system-extension APIs, D-Bus methods, Mojo endpoints, and Exo globals, followed by checking whether any accepts a request for an Ash-owned wallpaper child and desktop-scoped hit testing. Repeat separately on R144. Any absent method, denial, or only desk/system-modal surface falsifies that endpoint as the required boundary.

## Source-backed versus unresolved

**Confirmed from the reviewed source:**

- Ash creates and owns root/display containers and the wallpaper widget.
- The wallpaper view has background-specific input/context-menu behavior and the wallpaper widget is bottom-stacked.
- Ash has a platform drag/drop controller; App List has app-grid-specific drag/drop implementations.
- App Service provides app registry observation and Chrome-side icon/launch facilities, not desktop positions or rendering.
- The reviewed shell container IDs do not define a desktop-icon layer.

**Existing-stock-ChromeOS conclusion:** No reviewed public or runtime mechanism is a legitimate Ash extension point for a third-party desktop-icon surface. Developer Mode or root can enable local binary experimentation, but it cannot grant Chrome/Ash an unsupported public plugin API. Patching, injection, or rootfs remounting requires modifying system binaries/process state, breaks verified/update guarantees, and is not update-safe. It must not be classified as a stock-user deployment path.

**Not established by this source review:**

- Exact integration and dependency boundaries for the target ChromeOS release.
- Whether a proposed icon container can meet lock-screen, overview, desk-switch, accessibility, and multi-display requirements without additional Ash changes.
- A supported external TypeScript-to-Ash API.
- Actual native behavior on ChromeOS hardware, or any build/test result for the proposed component.

The next step is a small ChromiumOS/Ash prototype on a pinned source revision: create one non-launching test icon in the proposed layer, then verify stacking, hit testing, lock/unlock, overview, desk switching, display removal, and shelf coexistence before wiring persistence or App Service.
