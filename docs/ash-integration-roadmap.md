# CHOSDM Ash Integration Roadmap

**Research date:** 2026-12-22  
**Goal:** Persistent app and file icons on the existing Ash wallpaper desktop, with ChromeOS wallpaper, shelf, tray, and window manager retained.

## Executive finding

**Confirmed from current Chromium source:** Ash owns per-display root windows, shell containers, the wallpaper widget, desks, and system UI. Exo gives external Wayland clients window roles; it does not give them a wallpaper-desktop role. App Service already catalogs apps, serves icons, tracks readiness, and launches apps for a ChromeOS profile.

**Conclusion:** A genuine icon surface requires an Ash-owned UI component or an equivalent platform change. An external process cannot add it through the reviewed public APIs. App Service can replace CHOSDM's app catalog, but not its desktop state, placement, rendering, folders, or file-shortcut model.

**Recommended direction:** prototype an Ash-owned desktop component with a narrow browser/profile-side App Service adapter. Preserve CHOSDM's JSON v2 layout and TypeScript preview/state logic. Test whether the TypeScript UI can run as WebUI embedded inside an Ash-owned `views::Widget`; this is a **hypothesis**, not a confirmed supported extension point. If that path fails hit-testing, accessibility, or lifecycle requirements, use Ash Views for rendering and keep the TypeScript implementation as the preview and shared behavior reference.

The source links below point to Chromium `main` as inspected on the research date. They do not prove that the target ChromeOS release has identical APIs or that any proposed component has been built or run on device.

## 1. Ash integration points

### Wallpaper and shell layers

- [`RootWindowController`](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.h) is per root/display. It exposes the root window, shell containers by ID, shelf layout, work-area insets, event targeting, and a `WallpaperWidgetController`.
- [`WallpaperWidgetController`](https://chromium.googlesource.com/chromium/src/+/main/ash/wallpaper/views/wallpaper_widget_controller.h) is owned by `RootWindowController` and owns a wallpaper `views::Widget`. Its implementation creates that widget, tracks display geometry, and reparents wallpaper for the lock screen ([implementation](https://chromium.googlesource.com/chromium/src/+/main/ash/wallpaper/views/wallpaper_widget_controller.cc)).
- [`ShellWindowId`](https://chromium.googlesource.com/chromium/src/+/main/ash/public/cpp/shell_window_ids.h) defines a wallpaper container, a series of per-desk window containers, app-list/home-screen containers, shelf, lock-screen, and other system containers. The current list has no desktop-icon container.
- Ash's [window-manager overview](https://chromium.googlesource.com/chromium/src/+/main/ash/wm/README.md) describes ordinary app windows as widgets/windows parented to switchable containers and explains how desks control window visibility.

**Design inference:** add an Ash-owned view/layer as a separate shell surface above the wallpaper but below normal desk windows. Do not repurpose the wallpaper widget or claim the wallpaper container itself is an icon API: the wallpaper controller owns and reparents that widget during lock-screen transitions. A correct integration must also define whether icons are shared across desks or are desk-specific, and how each display maps to positions.

Ash must own lifecycle and visibility so icons cannot appear over the lock screen, sign-in screen, modal UI, or an unintended user profile. The empty desktop area should remain event-transparent; a full-screen overlay that captures clicks in blank space would interfere with wallpaper context menus and normal shell behavior.

### Input, drag, folders, and context menus

The existing Launcher is useful prior art, not a desktop layer:

- [`AppsGridView`](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/apps_grid_view.h) is a `views::View` with mouse/touch drag state, drop-format negotiation, drag callbacks, item movement, and folder-grid support.
- [`AppListItemView`](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/app_list_item_view.h) is a Views button with keyboard selection, drag support, and context-menu behavior.
- [`AppsGridView` tests](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/apps_grid_view_unittest.cc) show that this UI is tested with Ash's own test base and drag/drop machinery.

These are good patterns and potential code to reuse, but they are coupled to App List models, delegates, pagination, and launcher behavior. A desktop grid needs its own placement/persistence policy and must test file drops from Files, empty-area hit-testing, mouse and touch, desk switching, display changes, and context-menu ownership. A “refresh” operation should reload the manifest and reconcile it with current App Service state; it should not restart Ash or modify the wallpaper.

### External communication

The public sources reviewed expose no supported third-party API for attaching a view to an Ash shell container. Chrome's [extension API catalog](https://developer.chrome.com/docs/extensions/reference/api/) includes browser/window and app capabilities, but not a wallpaper-layer surface role. [`chrome.windows`](https://developer.chrome.com/docs/extensions/reference/api/windows) controls browser windows, not Ash container parenting.

App Service's own design says its `AppServiceProxy` is a per-`Profile`, in-process interface for consumers; it is not a general external-daemon API ([App Service architecture](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/README.md)). A custom Mojo or D-Bus bridge could be built as part of a ChromiumOS/Ash change, but that would be CHOSDM's private platform interface with its own authentication, versioning, and permission rules—not an existing supported API for ordinary installations.

## 2. App Service as CHOSDM's app registry

App Service is the right source of truth for installed applications. Keep the desktop manifest for *user choices* (pins, order, positions, folders), not a duplicate copy of the OS app database.

| CHOSDM need | App Service source/API | Implication |
|---|---|---|
| Stable application identity | `apps::App` has `app_type` and `app_id` ([`app.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app.h)). App types include ARC, Crostini, Chrome/Web apps, and system web apps ([`app_types.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_types.h)). | Persist an App Service ID, not a display label or shell command. Keep CHOSDM's item ID separate from the app's ID. |
| Name and changes | `App` has `name`/`short_name`; `AppUpdate` exposes `Name()` and change status ([`app_update.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_update.h)). | Display current app metadata and update it when publishers report changes. |
| App availability | `Readiness` includes ready, disabled, and uninstalled states; `show_in_launcher` is also available ([`app_types.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_types.h), [`app.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app.h)). `AppRegistryCache` can enumerate and observe updates ([`app_registry_cache.h`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_registry_cache.h)). | Show only eligible apps according to an explicit policy; disable or mark stale pins if an app becomes unavailable. Do not infer launchability from a saved manifest entry. |
| Icons | `App` supplies an `IconKey`; `AppServiceProxyBase::LoadIcon()` asynchronously loads icon data ([proxy header](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/apps/app_service/app_service_proxy_base.h)). | Cache by the app's changing icon metadata and refresh on updates; do not copy all icons into CHOSDM's app registry. |
| Launch | `AppServiceProxyBase::Launch()` and `LaunchAppWithIntent()` dispatch through the platform publisher ([proxy header](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/apps/app_service/app_service_proxy_base.h)). | Use the registered app identity and an appropriate launch source. Do not map app IDs to shell strings or invoke `sh -c`. File opens should use a validated intent/launch path and preserve ChromeOS file permissions. |

`AppRegistryCache` supports initial enumeration and live `OnAppUpdate` observation. `AppServiceProxyAsh` is a singleton per profile ([header](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/apps/app_service/app_service_proxy_ash.h)). This is suitable for a Chrome/Ash in-process consumer. Respect the Chromium dependency boundary: an Ash UI view should receive an Ash-facing model/delegate from the Chrome/profile integration rather than acquire a browser `Profile` or browser-only proxy directly from low-level Ash code.

App Service does **not** provide desktop coordinates, pin ordering, folders, context menus for CHOSDM, file storage, or wallpaper rendering. A separate application catalog is therefore unnecessary; a per-profile desktop-layout manifest remains necessary.

## 3. Preserve CHOSDM's existing work

The current [TypeScript state model](../TypeScript/desktopState.ts), [drag controller](../TypeScript/dragController.ts), [workspace](../TypeScript/desktopWorkspace.ts), [storage adapter](../TypeScript/storageAdapter.ts), and [JSON manifest](../desktopmod/etc/folders.json) already represent positions, folders, app/file items, drag merges, and v2 serialization. The [browser entry](../TypeScript/browserEntry.ts) and [browser storage adapter](../TypeScript/browserStorage.ts) are preview-specific: they use `localStorage`, IndexedDB, `window.open()`, and object URLs. Those browser operations are not a native App Service or ChromeOS file-launch bridge.

Recommended separation:

1. Retain the JSON v2 shape as the user-layout contract. The native integration should add an App Service identity field only through a deliberate backward-compatible migration; do not overload a label as identity.
2. Keep the TypeScript preview and tests. The TypeScript `StorageIO` abstraction can support a native host adapter if the code runs in an Ash-owned WebUI; otherwise its serializer/schema remains the compatibility reference for a C++ reader/writer.
3. Store positions and folder structure per user profile (and decide explicitly whether position is per display/per desk). The current `/usr/local/desktopmod/etc/folders.json` is install-prefix state, not a profile-scoped ChromeOS preference.
4. If preserving the TypeScript UI at runtime, test a privileged WebUI bundled with Chromium and embedded using [`views::WebView`](https://chromium.googlesource.com/chromium/src/+/main/ui/views/controls/webview/webview.h) inside an Ash-owned widget. `WebView` is a `views::View` that hosts a `WebContents`; this source fact does **not** prove that a full-screen WebView can safely be placed in the desktop layer or let blank desktop events pass through. Prototype hit-testing, accessibility, focus, shutdown, profile binding, and WebUI security before choosing it.
5. Give that WebUI a narrow, platform-owned Mojo/page-handler interface for app enumeration, icon loading, launch, and manifest read/write. Keep privileged operations in C++ and validate all messages. Do not grant the page arbitrary shell execution or filesystem access.
6. If WebUI embedding fails these tests, render with Ash Views. Keep the TypeScript implementation and JSON schema rather than deleting or rewriting the preview; share test fixtures for state/serialization to reduce behavioral drift.

The existing [native Makefile](../native/Makefile) and C program build/probe a normal xdg-shell client. They do not provide a route into Ash's root-window containers and are not the Ash renderer. They may remain useful as protocol diagnostics, but they are not prerequisites for an Ash-owned feature.

## 4. Strategy comparison

| Strategy | Feasibility / permissions | Complexity and security | Updates and architectures |
|---|---|---|---|
| **A. Ash-owned component integrated into ChromiumOS** | Feasible in principle. Ash creates and owns the desktop view; App Service is consumed in the Chrome/profile layer. No external process needs permission to parent arbitrary shell windows. | High platform complexity: stacking, event transparency, accessibility, desks/displays, lock/session lifecycle, files, prefs, and App Service updates. Keep app launching and file access behind platform APIs; do not execute manifest strings. | Best long-term compatibility if accepted upstream: normal OS updates carry the feature. Ash C++ can be built for supported x86-64 and ARM64 boards, but each target board/build must be compiled and tested. Upstream acceptance is not established. |
| **B. Modified Ash in a CHOSDM ChromiumOS build** | Feasible as a downstream build with the same in-process design. Requires control of the matching ChromiumOS source/build and a compatible board image; it is not a normal `/usr/local` add-on. | Same feature work as A plus image production, signing/installation policy, recovery, security updates, and user-data migration. A CHOSDM custom image has system-level trust and must be treated accordingly. | Highest ongoing burden: rebase and rebuild for each supported ChromeOS/ChromiumOS branch and board; OS updates can replace the modified system. Produce and validate separate board images, not merely two standalone binaries. |
| **C. External CHOSDM service plus small Ash bridge** | Feasible only if the Ash bridge and its IPC endpoint are also built into the platform. No reviewed official third-party endpoint exposes desktop placement or App Service to this daemon. | Adds a process boundary, IPC authentication/authorization, schema/version compatibility, service lifecycle, and a broader attack surface. A per-user service can own optional file watching, but Ash should still own display/input and App Service launch. A profile-scoped manifest or narrow Mojo channel is preferable to a root daemon. | The Ash bridge still needs release-specific integration; the service protocol must be maintained with it. ARM/x86 service binaries are not sufficient: the matching Ash build is required on both. |
| **D. Existing supported extension/customization API** | No equivalent mechanism found. Public Extensions APIs do not expose shell containers or wallpaper-layer rendering. App Service is internal C++/profile infrastructure, not an external app API. | Low cost only for non-equivalent features such as launcher/shelf pins; attempts to use browser windows or overlays change the user experience and intercept input. | Public APIs may be more stable, but cannot meet the desktop requirement. No ARM/x86 or update claim can make an API capability it does not provide. |

**Preferred:** A if ChromiumOS upstream accepts the feature; B for controlled experiments or a community distribution if A is not accepted. C is optional and should be introduced only for a demonstrated need for an external manager. D is a fallback to Launcher/Shelf, not desktop icons.

## 5. Distribution implications

The current [installer](../install.sh) and [reverse script](../reverse.sh) can install and restore files under `/usr/local/desktopmod` and user data they explicitly record. They cannot add code to Ash, insert a shell container, or preserve a patched Ash binary across ChromeOS updates. A genuine Ash implementation must be part of a ChromiumOS/ChromeOS build or be accepted into the platform. A service-only ordinary install can remain reversible, but it will not provide native icons without the platform bridge.

For a downstream build, maintain a source branch/patch set per supported release, build the target board image, and document the supported update/recovery route. Image rollback/recovery is separate from `reverse.sh`; do not present file reversal as reversal of a system image. Google’s [ChromiumOS Developer Guide](https://www.chromium.org/chromium-os/developer-library/guides/development/developer-guide/) describes obtaining source, building, installing, and testing platform changes.

ARM64 and x86-64 are possible build targets only when the selected ChromiumOS board/toolchain supports them. The existing dual-architecture C Wayland artifacts do not imply that Ash was built for either target. Treat each board and OS branch as its own compatibility target; do not advertise “all ARM64 Chromebooks” or “all x86 Chromebooks” from a successful generic compile.

## 6. Community testing: VM versus hardware

### x86-64 VM: supported first integration target

The official [ChromeOS VM guide](https://www.chromium.org/chromium-os/developer-library/guides/containers/cros-vm/) recommends `amd64-generic-vm` for open-source contributors and uses QEMU/KVM. It documents deploying locally built Chrome, running Chrome GTests with `--use-vm`, and running Tast tests in the VM. The [prebuilt VM guide](https://www.chromium.org/chromium-os/developer-library/guides/containers/prebuilt-vm-guide/) provides an `amd64-generic-vm-public` image for QEMU/KVM.

Use this to test Ash startup, view/layer ordering, mouse drag/drop, folders/context menus, app registry observation, manifest migration, and persistence across Ash/VM restarts. It can catch regressions, but it is not evidence that a specific Chromebook board or physical input/display path works.

### ARM64 emulation: not an established ChromeOS VM path

The official `cros vm` documentation says non-x86 boards are not supported by that workflow. QEMU can emulate ARM machines generally, but this research found no official generic ARM64 ChromeOS VM workflow that establishes the target Chromebook's boot, graphics, session, or Ash behavior. Treat ARM64 emulation as experimental unless a specific supported board image and tested QEMU configuration are identified. Cross-compilation or ARM64 unit tests do not validate the full ChromeOS session.

### Physical ChromeOS devices: required for release claims

Test on at least one actual device for every claimed target board/architecture and supported OS branch. Hardware testing is required for device-specific boot/image deployment, verified session and permissions, real touch/stylus/mouse behavior, display rotation/scaling and hotplug, shelf/work-area interaction, Files drag/drop, and update/recovery behavior. A QEMU VM cannot certify those properties.

### Proposed test layers

1. **State/unit tests:** manifest compatibility, app ID resolution, missing/disabled apps, position clamping across layout changes, folder moves, atomic persistence, and invalid-file rejection. Keep the current TypeScript tests.
2. **Ash unit/UI tests:** add Ash test coverage for per-root creation/destruction, stacking below app windows, blank-area event pass-through, mouse/touch drag, context menu, folder behavior, refresh, multi-display, desks, tablet mode, lock/unlock, and accessibility. Follow existing `AshTestBase`/App List test patterns.
3. **App Service integration tests:** verify names/icons/readiness updates and launch routing for built-in/system-web, web, ARC, and Crostini app types where available; do not assume every test image has all publishers.
4. **x86 VM end-to-end:** test first login, restart, service/Ash restart, state recovery, external file drops inside the VM, and no UI on sign-in/lock screens. Use Tast where a system-session test is appropriate; see [Tast running tests](https://chromium.googlesource.com/chromiumos/platform/tast/+/HEAD/docs/running_tests.md).
5. **Hardware acceptance:** repeat critical drag/drop, persistence, file launch, display, accessibility, and rollback tests on target ARM64 and x86-64 Chromebook boards and each claimed OS release.

## 7. Required platform and CHOSDM changes

1. Add an Ash-owned desktop-icon controller/view with a documented layer and per-display lifecycle. Add a dedicated container or equivalent explicit stacking mechanism rather than treating an app window or wallpaper widget as the icon surface.
2. Bridge Chrome/profile App Service data into the Ash UI. Observe registry updates; fetch icons through `LoadIcon`; launch through `AppServiceProxyBase`; decide which readiness and `show_in_launcher` states are eligible.
3. Preserve CHOSDM's user-authored JSON layout, but place it in per-profile persistent storage and define how it maps to App Service IDs. Use atomic storage/migration and keep browser storage preview-only.
4. Add safe file-drop handling and shortcut authorization; use ChromeOS intent/file APIs and permissions rather than persisting executable shell commands or arbitrary raw paths.
5. Define right-click menus, refresh semantics, folder behavior, and whether layout is shared across desks/displays. Implement accessibility and keyboard navigation alongside pointer behavior.
6. Keep `install.sh`/`reverse.sh` for optional CHOSDM data/helpers, but add a separate custom-image installation/recovery document if choosing B. Do not install an ordinary window client and label it native.

## 8. Confirmed facts, hypotheses, and open questions

### Confirmed from sources reviewed

- Ash owns root windows and named shell containers; wallpaper is a dedicated widget managed by `WallpaperWidgetController`.
- The current shell container list has wallpaper, desk, app-list/home-screen, and system UI containers, but no desktop-icon surface role.
- Ash App List already implements app icon views, drag/drop, folders, context menus, and tests; it is launcher-specific prior art.
- App Service provides per-profile app metadata, icon loading, readiness, updates, and launch operations. Its documentation describes an in-process consumer/proxy architecture.
- The official ChromiumOS VM workflow supports x86 boards and explicitly does not support non-x86 boards.
- Existing CHOSDM TypeScript can represent the layout, folders, moves, and serialization; the current browser launch/storage adapters are not native platform adapters.

### Hypotheses requiring a prototype or target-device test

- A transparent WebUI embedded in an Ash-owned `views::Widget` may preserve the TypeScript renderer/state while Ash owns its actual shell layer. WebView's generic embedding support does not prove correct shell event pass-through, WebUI policy, or supportability for this use.
- A new Ash-owned Views component can be inserted between wallpaper and normal desk windows without collateral effects, if lock/session/overview/shelf behavior is implemented and tested.
- A narrow, custom Mojo interface can safely bridge an external service to the Ash component. It is not an existing supported third-party interface.
- Specific ARM64 and x86-64 board/release combinations can be built and distributed by this project. The exact board matrix, image path, and update/recovery policy have not been established.

### Questions to resolve before coding

- Which exact ChromiumOS source branch and target Chromebook board(s) are in scope?
- Are desktop icons global across virtual desks, or distinct per desk? How should multi-display layout behave?
- Can the target product ship an upstream Ash change, or must CHOSDM own a custom image and its security updates?
- Is a custom platform build and its recovery process acceptable to users? If not, the native objective is blocked by the lack of a supported third-party surface API.
- Does the target App Service expose the intended terminal app with a stable app ID and icon on every target release? Confirm with the target profile/App Registry.
- Is the WebUI-in-Ash host acceptable after hit-testing, performance, CSP, and accessibility prototypes, or is a C++ Views renderer required?

## 9. Phased roadmap

### Phase 0 — Pin target and build baseline

- Choose the source branch, ChromeOS version, board identifiers, and distribution model.
- Build and boot the unmodified target VM/image first; record existing tests and rollback/recovery procedures.
- Confirm App Service entries and launchability for Terminal on the intended profile and release.

### Phase 1 — Prove the Ash surface seam

- In an Ash test build, add a minimal non-interactive icon view in a dedicated layer between wallpaper and normal windows.
- Verify wallpaper is unchanged, normal windows cover icons, and lock/sign-in/system UI always cover or hide them.
- Verify blank-area clicks reach the expected underlying desktop handling; test per-root creation, display removal, and desk transitions.
- Do not connect external Wayland surfaces or ship the prototype as a user installation.

### Phase 2 — Prove app catalog and TypeScript integration

- Feed one installed app's ID, name, readiness, and icon from App Service into the Ash component and launch it through App Service.
- Prototype the WebUI-in-Ash option with existing TypeScript behind a narrow privileged host API. Measure whether input, transparent hit-testing, accessibility, and profile-bound persistence work.
- If that bridge is not reliable, retain TS for preview/tests and use the same JSON schema as a native Views component contract.

### Phase 3 — Implement user layout and interactions

- Add per-profile persistence, schema migration, app pins, positions, folders, menus, refresh, drag/drop, and file shortcuts.
- Handle app install/uninstall/disable/icon changes through App Registry observers.
- Add unit/Ash/App Service tests before turning on the UI by default.

### Phase 4 — VM and hardware validation

- Use the official x86-64 ChromiumOS VM for end-to-end iteration and Tast tests.
- Build a separate target-board image and validate on real ARM64 and x86-64 Chromebooks for every claimed board/release.
- Test boot/session/lock behavior, file access, physical input, display changes, persistence, OS update behavior, and recovery.

### Phase 5 — Distribution decision

- Prefer an upstream ChromiumOS contribution if accepted and maintained.
- Otherwise publish versioned, board-specific custom images with explicit security-update ownership and image recovery instructions.
- Keep the existing reversible installer scoped to userland helpers/data; never imply `reverse.sh` can revert a modified Ash/ChromeOS image.

## Source and documentation index

- [Ash shell window IDs](https://chromium.googlesource.com/chromium/src/+/main/ash/public/cpp/shell_window_ids.h)
- [Ash root window controller](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.h) and [implementation](https://chromium.googlesource.com/chromium/src/+/main/ash/root_window_controller.cc)
- [Wallpaper widget controller](https://chromium.googlesource.com/chromium/src/+/main/ash/wallpaper/views/wallpaper_widget_controller.h)
- [Ash window manager overview](https://chromium.googlesource.com/chromium/src/+/main/ash/wm/README.md)
- [App List grid and item views](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/apps_grid_view.h), [item view](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/app_list_item_view.h), and [grid tests](https://chromium.googlesource.com/chromium/src/+/main/ash/app_list/views/apps_grid_view_unittest.cc)
- [App Service architecture](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/README.md), [`App`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app.h), [`AppUpdate`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_update.h), [`AppRegistryCache`](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/public/cpp/app_registry_cache.h), and [ChromeOS App Service proxy](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/apps/app_service/app_service_proxy_ash.h)
- [Views WebView embedding API](https://chromium.googlesource.com/chromium/src/+/main/ui/views/controls/webview/webview.h)
- [ChromiumOS Developer Guide](https://www.chromium.org/chromium-os/developer-library/guides/development/developer-guide/), [ChromeOS VM workflow](https://www.chromium.org/chromium-os/developer-library/guides/containers/cros-vm/), [prebuilt QEMU/KVM VM guide](https://www.chromium.org/chromium-os/developer-library/guides/containers/prebuilt-vm-guide/), and [Tast test execution](https://chromium.googlesource.com/chromiumos/platform/tast/+/HEAD/docs/running_tests.md)
