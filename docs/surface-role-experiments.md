# VM Surface Role Experiments

These are controlled, disposable-VM experiments. They establish which role the VM creates and how Ash manages that surface. An ordinary xdg-shell window is a **negative control** for wallpaper integration, not a workaround. Do not use the real `--window-preview` mode during these tests because its click handler writes a Terminal activation to CHOSDM's launch queue.

## Baseline capture

Before every experiment, record VM version/board, account UID/groups, exact socket path and permissions, probe ELF SHA-256, and the complete `--probe` output. Run as the normal user first. If a private global is absent or a request is denied, do not retry as root and call it authorized; record the failure and only run a separately labeled root diagnostic if the question is socket permission behavior.

The upgraded `desktopmod-icon --probe` prints all advertised global interface names/versions/registry names, bind results for `wl_compositor`, `wl_shm`, `xdg_wm_base`, and `wl_seat`, and seat capabilities. It does not create a surface. Aura and remote-shell are reported as advertised-only and are not bound by this mode.

## Experiment matrix

| Interface / experiment | How to establish access | Surface role and what to observe | Do not infer |
|---|---|---|---|
| `wl_compositor` + `wl_shm` baseline | `./desktopmod-icon --probe` | Basic bind acceptance; no surface. | A bind is not an Ash window role. |
| `xdg-shell` ordinary toplevel | First run `--smoke-test` to verify create/configure/buffer/close. For manual UI behavior, run `./desktopmod-icon --xdg-role-test` from the VM GUI session. | Surface title explicitly says “ordinary window”. Observe compositor placement, decoration, taskbar/window-switcher presence, activation/focus, whether normal apps cover it, pointer enter/motion/buttons, and whether it remains through lock/unlock. Close via the window manager or Ctrl+C in the launching shell. This diagnostic mode never launches an app or writes the launch queue. | This role is expected to be an ordinary app window. It cannot prove wallpaper stacking, even if borderless or visually placed over wallpaper. |
| Aura shell / `zaura_shell` | First establish global advertisement. No C binding is attempted by current probe. Inspect the exact target protocol version and check an explicit request only if a generated client and safe request are available. | Record request accepted/rejected and resulting window role/stack from Ash UI. Aura requests apply to a toplevel; record bounds/z-order request separately from compositor placement. | Advertising/binding does not imply a wallpaper or below-normal role. |
| Remote-shell V1/V2 | Attempt only if the actual user socket advertises it. Confirm a client can bind; record any Wayland protocol error. Exo documentation calls remote-shell ARC++-specific, so advertisement on the generic user socket is a VM observation, not an assumption. | Only test the documented normal/default role first. Do not request system-modal/overlay, trusted-pinned, always-on-top, system UI, or other privilege-like modes as desktop substitutes. Record the selected container/window behavior. | A successful bind or remote surface does not authorize arbitrary Ash container IDs. Desk or system-modal is not wallpaper. |
| Any newly discovered desktop-related global/service | Identify owning source/component and documented authorization before sending a request. | Record exact request, caller identity, error/result, owning component, stacking, input and lifecycle. | Name similarity is not evidence of desktop semantics. |

## Manual observation protocol for xdg-shell negative control

Use one VM display and one known ordinary app window. Run the diagnostic only from the GUI session's user context and leave it untouched during the first observations.

1. Confirm the diagnostic title and whether Ash shows it as a normal window in overview/taskbar/window switching.
2. Place/activate a normal application window over the diagnostic, then minimize/close it. Record who covers whom and whether the diagnostic can be focused.
3. Move and click over the diagnostic, then outside its bounds. Capture its pointer trace only if `DESKTOPMOD_WAYLAND_INPUT_TRACE=1` was set. The trace reports events delivered to the diagnostic surface; it is not global input evidence.
4. Lock and unlock the VM. Record whether the client process survives, whether its surface is hidden/reparented, and whether it reappears. Never enter credentials into the diagnostic.
5. Close the diagnostic and verify the launch queue did not gain an entry.

This experiment is designed to show xdg-shell's normal-window behavior. A negative result against any one acceptance property disqualifies xdg-shell. A positive “stays visible” observation cannot make it a desktop layer.

## Per-experiment record

For each run, copy exact values into `docs/vm-capability-results.md` or an attached timestamped artifact:

```text
Experiment ID / UTC:
VM release / board / architecture:
Caller UID, groups, XDG_RUNTIME_DIR, WAYLAND_DISPLAY:
Socket path, owner/group/mode:
Probe binary SHA-256:
Interface advertised? Registry name/version:
Protocol bind succeeded? Exact stderr/protocol error:
Surface role created? How verified:
Stacking relative to wallpaper and normal app:
Taskbar / overview / window switching behavior:
Input delivered inside bounds:
Input delivered outside bounds:
Lock result / unlock result / process survival:
Launch queue unchanged? (required for xdg role-test mode)
Observed / inferred / untested:
```

## Gate to a desktop proof

Only a discovered interface that can provide wallpaper < icon < normal app stacking, icon-bounds-only targeting, blank-space pass-through, lock/session correctness, and in-session persistence can advance to a desktop PoC. No such interface has yet been observed in the R144 VM. If these semantics are absent, record the missing operation/container and stop at the negative result.
