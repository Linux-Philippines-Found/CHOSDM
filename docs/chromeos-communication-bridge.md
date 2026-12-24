# ChromeOS Communication Bridge

**Research basis:** Chromium `main` source links below, reviewed 2026-12-23. Verify against the exact ChromeOS build before relying on version-specific behavior.

**Target-version follow-up:** The physical target reports Chrome 137.0.7151.137 / ChromeOS 16267.66.0. The public Chromium source tag `137.0.7151.137` resolves to commit `592377329b52f255d5f7fc6be8e4141bee793413` ([tag and commit](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137)). This is the closest public browser-source pin for hana, not yet proof of the exact ChromeOS buildspec: ChromeOS can use platform-specific manifest revisions and patches. Resolve the 16267.66.0 buildspec/device build details before attributing every ChromeOS-specific path below to hana. Current `main` and the R144 VM remain separate targets.

## Finding

No public C API exposes the user's complete ChromeOS app registry or allows a user process to create Ash desktop UI. Several useful interfaces exist, but each has a narrower role. The strongest existing integration surface, App Service, is in-process and profile-scoped in Chrome. Mojo is used across trusted ChromeOS components, but ordinary C processes do not receive arbitrary Mojo service bindings.

## Interface classification

| Interface | Classification | What CHOSDM can use it for | Limitation |
|---|---|---|---|
| Wayland `wl_registry`, `wl_output`, `wl_seat`, `wl_data_device` | Supported compositor protocols, access subject to socket permissions | Observe output metrics; receive pointer/touch/keyboard and drag data for a surface owned by the client | Input is routed to the client's surfaces. Outputs/seats do not grant wallpaper placement or global input hooks. |
| `xdg-shell` | Supported window-role protocol | Create compositor-managed toplevels/popups | A toplevel is a normal Ash-managed window, not a desktop layer. |
| `zaura_shell` / `zaura_toplevel` | ChromeOS-specific, private/unstable protocol | Window bounds requests, desk/workspace notifications, window metadata, z-order requests, output metrics | Still operates on toplevels. Z-order choices are `normal`, `floating_window`, `floating_ui_element`, `security_surface`; no wallpaper/below-normal desktop role. |
| `zcr_remote_shell_v1/v2` | ChromeOS-specific, private protocol; server advertisement is gated by Exo `SecurityDelegate::CanAccessRemoteShell()` | Client-controlled managed surfaces, bounds, workspace/display and focus updates where the server exposes the global and the client can connect | Exo README describes it as ARC++-specific. A default-delegate `true` result alone does not establish advertisement on the generic user socket. Source maps `DEFAULT` to active desk and `OVERLAY` to `SystemModalContainer`; neither is wallpaper. Target runtime advertisement remains untested. |
| Chrome App Service | Supported internal ChromeOS interface | Enumerate profile apps, observe readiness changes, load icons, launch by app ID | `AppServiceProxyAsh` is a Chrome/Profile C++ API, not an external C API or general D-Bus service. Requires a Chrome-side bridge. |
| Mojo | Internal IPC technology | Suitable for a first-party Ash/Chrome host and a narrow helper interface | No public broker gives arbitrary processes a `Profile`, `AppServiceProxyAsh`, or shell-container capability. C would need generated C++ bindings or a C ABI shim. |
| ChromeOS D-Bus (`Cicerone`, `Concierge`, `SessionManager`, etc.) | Existing system services with service-specific authorization and semantics | Device/VM operations and some session/system status | Not a general desktop API. Cicerone app launch/icon methods are VM/container-oriented and do not enumerate all ChromeOS, ARC, web, and system apps. Some system methods are privileged or policy-scoped. |
| `chrome.management` / extension APIs | Supported only inside the Chrome extension model | Limited extension/app metadata or launching of eligible extension apps | Cannot enumerate all App Service publishers or parent surfaces into Ash containers. A background extension does not become an Ash desktop renderer. |
| `/usr/local` binaries, `crossystem`, `debugd` | Supported user-space storage/diagnostic access varies by device | Store/run ordinary user-space tools where permissions permit | Does not extend Ash or grant App Service. Root/Developer Mode does not create a plugin ABI. |

## Exo's private remote-shell is a real but insufficient interface

The prior wording that the default user's socket “may expose” remote-shell from `ChromeSecurityDelegate::CanAccessRemoteShell() == true` overstated what that delegate fact proves. Current Exo documentation describes `zcr_remote_shell` as a Chromium-specific protocol used exclusively by ARC++ ([Exo README](https://chromium.googlesource.com/chromium/src/+/main/components/exo/README.md)). A true delegate result means a server using that delegate may pass the policy gate; it does not prove that the generic user socket binds/advertises the global to arbitrary clients. Keep these claims separate: (1) the API exists and its server policy can gate advertisement; (2) ARC++ is its documented intended client; (3) whether the target's generic `/run/chrome/wayland-0` advertises it is **untested** until probed on that target. Guest OS servers use a stricter delegate in current source. The Unix socket permissions remain the first connection gate.

The protocol is materially more capable than `xdg-shell`: it lets a client request bounds and use Ash-managed shell surfaces. Its exact source mapping is decisive:

- V1/V2 `CONTAINER_DEFAULT` -> `ash::desks_util::GetActiveDeskContainerId()` (verified in reviewed source; pin exact target buildspec before treating as hana fact).
- V1/V2 `CONTAINER_OVERLAY` -> `ash::kShellWindowId_SystemModalContainer` (same target-version caveat).
- Unknown container values fall back to the active desk container.

Therefore `DEFAULT` is a managed application/desk surface, not a wallpaper icon layer. `OVERLAY` is a system-modal container, above normal content, and is behaviorally wrong and unsafe for a desktop. The `set_window_type` values include normal/system UI semantics such as hide-in-overview; they do not reparent a surface to wallpaper. Aura's `set_z_order` levels likewise have no below-normal/background value.

The per-VM Wayland servers are even more restricted: `GuestOsSecurityDelegate::CanAccessRemoteShell()` returns false, and Guest OS server creation uses that delegate. Crostini also violates CHOSDM's no-24/7-VM requirement.

## Exact enforcement boundary and call path

This section separates protocol-level absence from authorization denial. An external process is not generally rejected merely for being external: if it can connect to Exo's Unix socket, Exo can create normal client surfaces for it. The limitation is that the external protocols provide only compositor-defined roles, and Ash retains ownership of the parent containers and input target tree.

### Wayland connection to Ash window

The relevant current-source path is:

1. **Socket connection — Exo server boundary.** `components/exo/wayland/server.cc`, `Server::Open()` chooses/creates the Wayland socket under `XDG_RUNTIME_DIR`; the Unix socket's filesystem owner/mode/group decides which local processes can connect. `Server::Initialize()` registers the globals implemented by that Exo server. This is an OS socket authorization check, not an Ash desktop permission. A process that cannot connect is rejected at this boundary; a process that can connect still receives only the advertised protocols.
2. **Surface resource — Exo surface boundary.** `components/exo/wayland/surface.cc` handles `wl_compositor.create_surface` and creates an `exo::Surface` associated with the Wayland client. Buffer commits let Exo update that surface. Creating a `wl_surface` alone does not create an Ash desktop view or choose a root container.
3. **Role assignment — protocol boundary.** `components/exo/wayland/xdg_shell.cc` handles `xdg_wm_base.get_xdg_surface`; remote-shell V1/V2 handlers are in `zcr_remote_shell.cc` and `zcr_remote_shell_v2.cc`. Their paths ask `Display` to create the corresponding shell surface for the Exo `Surface`. `Display::CreateShellSurface()` / `CreateOrGetClientControlledShellSurface()` in `components/exo/display.cc` reject an already role-assigned surface (`Surface::HasSurfaceDelegate()`); a second incompatible role is rejected. This is a real rejection condition, but it prevents role conflicts, not external-client desktop insertion. The role available to a client is determined by the globals its server exposes and the protocol it binds.
4. **Container selection — Exo policy boundary.** Standard `xdg-shell` creates an `XdgShellSurface` using the active desk container. Remote-shell maps its client-provided enum in `RemoteSurfaceContainerV1/V2`: `DEFAULT` resolves to `desks_util::GetActiveDeskContainerId()`, `OVERLAY` resolves to `kShellWindowId_SystemModalContainer`, and unknown values fall back to the active desk. There is no desktop-icon/wallpaper enum. The source makes a container decision; it does not accept arbitrary `ShellWindowId` values from the client.
5. **Ash parenting and stacking — ownership boundary.** `components/exo/shell_surface_base.cc`, `ShellSurfaceBase::CreateWidget()` selects its Aura context/parent from the already selected container (`ash::Shell::GetContainer(root_window, container_)` for non-desk containers; desk context for desk surfaces). `RootWindowController::CreateContainers()` and `ShellWindowId` define and construct the Ash container hierarchy. `RootWindowController` owns those roots/containers and installs Ash's parenting/stacking controllers. The external Wayland client never receives an Aura window pointer, `RootWindowController`, or general parenting client; it can request only the role-specific operations Exo exposes.
6. **Input targeting — Ash/Aura boundary.** Ash's root/window targeters select the top eligible Aura window under pointer/touch/keyboard targeting. Exo forwards events belonging to the client surface/window through Wayland. This gives the client input for its own Ash-managed window, not a desktop-wide input subscription. Setting an Exo window's input region can shape that window's own target area; it does not make the window a wallpaper child or grant pass-through routing as a desktop icon layer.
7. **Session ownership — Chrome/Ash lifecycle boundary.** Chrome creates the default Exo server and supplies its `SecurityDelegate`; the server and Ash roots live with the Chrome/Ash session. ChromeOS `session_manager` starts/manages Chrome and publishes lifecycle signals, but does not export a method to register an external process as a persistent Ash child. Remote-shell can create a managed window in its defined container, not a session-owned Ash component.

**Classification of the enforcement points:**

- **API absent:** no external Wayland request, extension API, Mojo broker, D-Bus method, or session service was found that says “register this view as an Ash wallpaper desktop component.” This is absence of a supported operation, not a denial response.
- **API exists and may reject:** Unix socket access can fail by filesystem permissions; Exo security delegates can withhold remote-shell globals; surface role assignment rejects a second role. These checks are real but do not establish a desktop role.
- **API exists but has insufficient stacking:** `xdg-shell` and remote-shell create normal/Ash-managed windows. Remote-shell's current-source container enum selects active desk or system-modal, neither wallpaper. Aura shell z-order values similarly lack a wallpaper desktop role.
- **Private remote-shell availability is not assumed:** Exo README documents it for ARC++; the default Chrome delegate check alone is not evidence that arbitrary native clients receive it on hana or the VM. A probe is required for each target, and a positive global advertisement still would not add the missing container role.
- **Potential supported integration under existing permissions:** a Chrome extension can ask Chrome to launch a registered Native Messaging host, and that host can exchange data with the extension. This may bridge model/app actions if installed and authorized, but it cannot parent an Ash view. App Service can serve the Chrome-side app model/launch role, but is not available as a generic external C service.
- **Requires platform capability:** Ash must itself create/authorize a desktop component in its root/container hierarchy, or Exo/Ash must add a narrowly scoped desktop-surface role and parent/target policy. Either is a platform change. A local package cannot make the installed Ash process acquire that ownership.

### Authorization and ownership matrix

| Boundary | Owner | Authorization / condition | External process result |
|---|---|---|---|
| Wayland socket | Chrome-owned Exo server + OS socket | Filesystem socket permissions; server-specific security delegate for private globals | May connect and bind permitted globals; no general Ash privilege follows. |
| Exo surface/role | Exo implementation in Chrome | One role/delegate per `exo::Surface`; role-specific protocol must be advertised | Can create an allowed `wl_surface` and window role; cannot invent a new role in a client binary. |
| Shell container | Ash root/controller; Exo maps protocol role to selected container | Exo's fixed role/container mapping and server policy | Can request supported enum values; cannot pass an arbitrary container ID or take container ownership. |
| App Service | Chrome/profile process | Profile-scoped App Service proxy and publisher availability | No generic C binding; requires a Chrome-side adapter or extension-mediated operation. |
| Persistent session UI | Chrome/Ash startup and root lifecycle | Platform-owned registration/creation code | No documented third-party registration call found. Native Messaging lifetime does not become Ash UI lifetime. |

### Existing extension and UI precedents

- **ChromeOS System Extensions:** current source has an extension-system-based platform under `chrome/common/chromeos/extensions/` (`ChromeOsSystemExtensionInfo`, API permission/provider and manifest handlers). This is a controlled API surface, not a loader for arbitrary native Ash views. The presence of the framework is not a registration precedent for root windows. Verify exact API allowlist and target availability against the OS buildspec.
- **Accessibility:** extension accessibility APIs manage named accessibility settings, and Chrome/Ash accessibility components have privileged internal integration. These provide settings/assistive functions, not permission to parent persistent desktop widgets. A focus/event observation capability is not equivalent to wallpaper composition authority.
- **Native Messaging:** `runtime.connectNative` starts a separately registered native host under Chrome and uses an origin/permission contract. It is a plausible message bridge, not a standalone service-registration mechanism. The extension still owns only Chrome extension/browser UI; the host does not gain Aura parenting privileges.
- **Ash Mojo:** Ash and Chrome register/bind interfaces inside trusted process/service boundaries. No general external local-process broker for `RootWindowController`, shell containers, or App Service was identified. The interface must be explicitly registered and exposed by platform code before an external client can bind it.
- **Session and system D-Bus:** `org.chromium.SessionManager` handles session lifecycle; VM/Cicerone APIs handle their specific VM/app domains. They can be callable by native clients when service policy allows, but no reviewed method creates an Ash desktop child.
- **Platform-owned UI registration:** current Ash construction is by platform code: root initialization, controller ownership and container creation. This is the relevant precedent, but it is internal construction, not an external plug-in registration API.

## Candidate remaining and falsification experiment

The strongest stock-compatible hypothesis is **extension-mediated Native Messaging for a limited C runtime bridge**, with the extension/profile side using supported Chrome APIs where available. It could validate a useful state or app-launch IPC design without Crostini. It does **not** currently provide wallpaper integration, so it cannot by itself meet the full deployment mission.

To falsify the “no stock desktop registration API” hypothesis without changing binaries or creating an ordinary-window workaround: on hana-rev3, record the complete `chrome://version` build details and exact installed extension/system-extension policy; inspect only installed/documented API registrations and accessible D-Bus/Mojo/Exo endpoints as the intended non-root user; then test whether any authorized endpoint accepts a request to create/attach an Ash-owned view with a wallpaper-to-app stack position and desktop-scoped hit testing. A denial, absent method, or only normal-window role falsifies the candidate API. Repeat independently on the R144 VM; do not transfer results. Native Messaging round-trip alone is not a positive result for desktop registration.

## API flow for apps

```mermaid
sequenceDiagram
  participant UI as Ash desktop view
  participant Adapter as Chrome/Profile adapter
  participant AS as AppServiceProxyAsh
  participant Pub as App Service publisher
  UI->>Adapter: activate stable app_id
  Adapter->>AS: Launch(app_id, launch_source, window_info)
  AS->>Pub: dispatch to Chrome/ARC/Guest OS publisher
  Pub-->>AS: launch result / instance updates
  AS-->>Adapter: AppRegistryCache and InstanceRegistry events
  Adapter-->>UI: name/readiness/icon/instance changes
```

The app database must not be reconstructed from command strings. The C process should receive a narrow model feed and launch results through a platform-owned adapter. `AppServiceProxyAsh` provides the in-process API; the external bridge is missing today.

## Display, input and session events

- `wl_output` and xdg-output report output geometry, mode, scale, transform and changes. Exo's `OutputController` observes Ash display changes and sends protocol updates.
- `wl_seat` reports pointer and touch capability, and keyboard when built with the relevant XKB support. Events are delivered to the surface under compositor hit-testing; there is no global desktop input stream for an external client.
- `zcr_remote_shell` also reports workspace/layout/display-related events when authorized, but that does not alter its container role.
- No reviewed external C session-start/lock/login API creates or manages a persistent Ash child. Chrome/Ash itself observes user/session state internally. A future host should own hide/show and launch the C runtime for the active profile.

## Bridge recommendation

Add no generic privileged D-Bus endpoint. The smallest safe design is an Ash-owned C++ adapter with a versioned, allowlisted C ABI or authenticated `SOCK_SEQPACKET` channel for CHOSDM's C modules. It should expose only typed operations: list eligible apps, load icon, launch app ID, read/write the user's layout, and deliver display/session/app events. It must not expose arbitrary shell execution, arbitrary container parenting, or unrestricted file paths.

That adapter and Ash view must be shipped by ChromeOS through an official update. A C user-space package cannot register it on stock ChromeOS today.

## Source references

- [Exo default setup and Chrome security delegate](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/exo_parts.cc)
- [ChromeSecurityDelegate](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/ash/exo/chrome_security_delegate.cc)
- [Guest OS security delegate](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/ash/guest_os/guest_os_security_delegate.cc)
- [Exo Wayland server globals and socket](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/server.cc)
- [Remote shell V1 container mapping](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/zcr_remote_shell.cc)
- [Remote shell V2 container mapping](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/zcr_remote_shell_v2.cc)
- [Aura shell protocol](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/protocol/aura-shell.xml)
- [App Service architecture](https://chromium.googlesource.com/chromium/src/+/main/components/services/app_service/README.md)
- [ChromeOS AppServiceProxyAsh](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/apps/app_service/app_service_proxy_ash.h)
- [Crostini-only VM applications D-Bus provider](https://chromium.googlesource.com/chromium/src/+/main/chrome/browser/ash/dbus/vm/vm_applications_service_provider.h)
- [Chrome 137.0.7151.137 public Chromium tag](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137)
- [Chrome 137 Exo server](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137/components/exo/wayland/server.cc)
- [Chrome 137 Exo remote-shell V1](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137/components/exo/wayland/zcr_remote_shell.cc)
- [Chrome 137 Exo remote-shell V2](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137/components/exo/wayland/zcr_remote_shell_v2.cc)
- [Chrome 137 Ash root controller](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137/ash/root_window_controller.cc)
- [Chrome 137 shell window IDs](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137/ash/public/cpp/shell_window_ids.h)
- [Remote-shell protocol definition](https://chromium.googlesource.com/chromium/src/+/refs/tags/137.0.7151.137/third_party/wayland-protocols/unstable/remote-shell/remote-shell-unstable-v1.xml)
- [Exo README: intended protocol clients](https://chromium.googlesource.com/chromium/src/+/main/components/exo/README.md)
- [Exo display surface-role checks](https://chromium.googlesource.com/chromium/src/+/main/components/exo/display.cc)
- [Exo shell-surface parenting](https://chromium.googlesource.com/chromium/src/+/main/components/exo/shell_surface_base.cc)
- [Exo Wayland surface resource implementation](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/surface.cc)
- [Exo xdg-shell role handler](https://chromium.googlesource.com/chromium/src/+/main/components/exo/wayland/xdg_shell.cc)
