# Native C Module Design

**Status:** proposed C-first runtime contract. No module here can draw in Ash until a first-party host exists; see [desktop layer integration](desktop-layer-integration.md).

## Process topology

```mermaid
flowchart TB
  Host[Ash Desktop Host\nC++ shell/profile adapter]
  Supervisor[chosdm-supervisor\nC17 session process]
  Bus[Versioned local event/message bus]
  Grid[grid module]
  Input[interaction module]
  Scene[scene + widgets module]
  Store[persistence module]
  Bridge[chrome bridge client]
  Diag[diagnostics module]
  Host <-->|typed API / authenticated IPC| Supervisor
  Supervisor <--> Bus
  Bus <--> Grid
  Bus <--> Input
  Bus <--> Scene
  Bus <--> Store
  Bus <--> Bridge
  Bus <--> Diag
  Bridge --> Host
```

`Ash Desktop Host` is the trusted owner of the actual surface. The supervisor and modules own the desktop model, not shell containers, focus, global pointer capture, or profile privileges.

## Modules

| Module | C-owned responsibility | Host boundary |
|---|---|---|
| `supervisor` | Spawn/restart workers, version negotiation, graceful shutdown, health timers | Started/stopped by the Ash host for an authenticated active profile; a standalone user binary has no supported auto-start guarantee today |
| `event_bus` | Sequence, route, validate and log versioned C messages | Unix-domain `SOCK_SEQPACKET` for separate workers; private in-process queue for static-linked builds |
| `grid` | Logical desktop coordinates, cell snapping, collision handling, folder membership, selection, refresh | Receives output work areas/scale and app eligibility as data; never queries Ash directly |
| `interaction` | Pointer/touch/keyboard state machine, drag threshold, selection rectangle, context action intent | Receives only events routed by Ash hit testing; does not grab global input |
| `scene` | Items, labels, icon handles, selection state, widget models, C render commands | Emits a scene/display list; no `wl_surface` or top-level-window creation in production path |
| `chrome_bridge` | C-facing operations for app records, icon bytes, launch result, display/session events | Implemented by a small first-party C++ adapter using `AppServiceProxyAsh`, Ash display/session observers and the host view |
| `persistence` | Versioned layout encode/decode, validation, migration, atomic snapshots and recovery | Host provides profile-specific storage callbacks/handles. No writes to Ash system paths or assumed shared `/usr/local` profile state |
| `widgets` | Clock/calendar models, weather state, metrics view models, per-widget configuration | Time from local monotonic/wall clock; weather requires user consent/network provider; resource metrics require an explicitly supported source |
| `diagnostics` | Structured logs, counters, module heartbeat, last-known-good state, crash records | Host forwards logs/health and decides whether to restart the top-level service |

## C ABI boundary

Keep structures opaque and version every entry point. C++-only Chrome objects (Profile, Mojo remotes, `gfx::ImageSkia`, `views::Widget`) must not cross directly into C modules.

```c
struct chosdm_host_v1;
struct chosdm_module_v1;

struct chosdm_host_callbacks_v1 {
  uint32_t struct_size;
  uint32_t abi_version;
  int (*list_apps)(void *ctx, uint64_t request_id);
  int (*load_icon)(void *ctx, uint64_t request_id,
                   const char *app_id, uint32_t dip_size);
  int (*launch_app)(void *ctx, uint64_t request_id,
                    const char *app_id, uint64_t display_id);
  int (*read_layout)(void *ctx, uint64_t request_id);
  int (*write_layout)(void *ctx, uint64_t request_id,
                      const uint8_t *bytes, size_t length);
  void *ctx;
};
```

This is a design sketch, not an existing API. Callback return means request accepted; results/events arrive asynchronously with request IDs. Validate all lengths, IDs, enum values and profile/session ownership at the adapter. Do not provide `exec`, arbitrary paths, arbitrary URL launches, raw Mojo handles or Ash container IDs.

## Inter-module wire contract

For independently supervised workers, use a private Unix `SOCK_SEQPACKET` socket under the session runtime directory with mode `0600`; pass descriptors only for icon/frame buffers and close them after acknowledgement. Proposed message header (network byte order):

```text
magic[4] = "CHSD" | major:u16 | minor:u16 | type:u16 | flags:u16
sequence:u64 | request_id:u64 | payload_length:u32 | payload bytes
```

Reject unknown major versions, oversized messages (initial limit 1 MiB), duplicate sequence numbers, truncated packets, invalid UTF-8/IDs, and out-of-range coordinates. Use typed payload schemas rather than command strings. Define a CDDL schema and fuzz the decoder before adding worker processes.

Initial message kinds:

- `APP_SNAPSHOT`, `APP_DELTA`, `ICON_RESULT`, `APP_LAUNCH`, `APP_LAUNCH_RESULT`
- `DISPLAY_ADDED`, `DISPLAY_CHANGED`, `DISPLAY_REMOVED`, `SESSION_STATE`
- `LAYOUT_LOAD`, `LAYOUT_SAVE`, `LAYOUT_ACK`, `LAYOUT_INVALID`
- `POINTER`, `KEY`, `TOUCH`, `DROP`, `ITEM_ACTIVATED`, `CONTEXT_ACTION`
- `SCENE_DIFF`, `FRAME_ACK`, `HEALTH_PING`, `HEALTH_PONG`, `SHUTDOWN`

Input and launch messages carry stable app/item identifiers, not executable commands. Drop data must be converted to a host-authorized file token/intent; the C module must not persist a transient file path as durable permission.

## Rendering model

Prefer C modules generating a retained scene/display list (rectangles, text runs, icon handles, widget primitives, damage bounds) and a first-party Ash Views adapter painting it with Chrome's existing Skia/Views stack. This retains low redraw cost and native event/accessibility behavior without making a C window the desktop.

A software ARGB buffer can be used for a version-one prototype, but pixel copies across IPC can be costly. Use shared-memory buffers only after profiling; bound dimensions and reject stale generations. Do not add a runtime Cairo/GL dependency to the ChromeOS host without an approved package/build dependency. Standalone Wayland rendering remains diagnostic only.

## Persistence format

Keep the current JSON v2 layout as the compatibility source of truth. For the native C process, the host adapter can pass serialized bytes; C validates and migrates a versioned model. Future format changes require explicit schema version, stable App Service ID, per-display coordinate space, optional desk key, folder references, and widget config. Save atomically (temporary file plus replace or Chrome PrefService transaction), retain last-known-good data, and recover from invalid/truncated snapshots without silently replacing user state.

## Build and dependencies

- C core: C17, CMake or GN (final choice depends on official host), compiler warnings as errors, sanitizers/fuzzing for decoders.
- C/C++ boundary: C-compatible header; C++ host compiles in Chromium's GN graph. Avoid dlopening arbitrary user modules into Chrome/Ash.
- Current diagnostic only: `libwayland-client`, `wayland-scanner`, `wayland-protocols`, `pkg-config`, `make`, C compiler.
- No `libwayland` dependency is needed for the eventual C core if Ash owns drawing and supplies inputs through the host API.
- Linux C test runner: ordinary Ubuntu x86_64; ChromeOS integration tests require ChromiumOS/Ash test targets and the pinned image branch.

## Concurrency and recovery

Use one owner for mutable layout state. Worker replies are marshalled to the supervisor event loop; events include generation numbers so late icon/display results are discarded. On worker failure, restart with bounded backoff, reload last-known-good layout, reconcile app IDs against a fresh App Service snapshot, and ask the host to reconstruct the scene. The host remains responsible for hiding the view during lock/sign-in and for shutdown ordering.
