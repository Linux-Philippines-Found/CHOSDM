# Desktop Integration Proof of Concept

## Current status: blocked before implementation

No qualifying VM interface has been observed yet. The xdg-shell role is an ordinary toplevel and is only a negative control. Aura/remote-shell availability and authorization remain unobserved on R144. Therefore this repository does **not** contain a wallpaper desktop PoC, and no ordinary application window is presented as one.

The C-first runtime remains a candidate. The first visual proof could be implemented in C only after an existing authorized platform interface is demonstrated to own a wallpaper-level surface. If the interface is Ash-internal, the proof requires a platform-provided host and does not satisfy stock deployment merely because it runs in a custom VM build.

## Entry criteria

Proceed only after a recorded VM experiment demonstrates all of these through the same interface, as the intended non-root user:

1. Surface is above wallpaper and below an ordinary application window.
2. Events target the component only within its icon bounds; blank desktop remains pass-through.
3. Ash does not expose it as an ordinary taskbar/window-switcher app.
4. Lock/unlock hides and restores it without exposing private UI.
5. It persists under the active user's session lifecycle without a permanent Crostini VM.
6. Interface authorization and session ownership are documented or confirmed from the VM's actual source/API contract.

A protocol global, successful `wl_surface`/`xdg_toplevel`, custom bounds, transparency, or a fullscreen display is not sufficient.

## Minimal proof scope if entry criteria pass

- One inert icon with a fixed, documented test label.
- No launcher, app registry, folder, widget, persistence, or arbitrary file access.
- No app-launch action.
- Explicit output naming the granted interface and surface role.
- One normal app window for stack comparison, and a blank-space click test.
- A short test record showing lock/unlock and session behavior.

## If entry criteria fail

Do not add a surface PoC. Record the precise missing capability in `docs/vm-capability-results.md`: for example, absent desktop-surface role, no below-window container, no external child registration call, or input targeting limited to the client's own window. Keep the observation separate from source expectations and repeat only on another explicitly named target.
