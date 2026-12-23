# CHOSDM interactive Wayland input testing

The existing [headless smoke test](./wayland-headless-testing.md) uses
Weston's headless backend. That backend creates an output without physical
display hardware, but in the tested Weston 13 environment it advertises no
pointer capability. The smoke test therefore verifies surface setup and
rendering, not input delivery.

## Input injection options

Weston provides an internal test protocol with `move_pointer`, `send_button`,
`device_add`, and related requests. Its implementation can create a virtual
seat with a pointer. Weston uses it in its own pointer tests:

- [weston-test.xml](https://gitlab.freedesktop.org/wayland/weston/-/blob/13.0.0/protocol/weston-test.xml)
- [weston-test.c](https://gitlab.freedesktop.org/wayland/weston/-/blob/13.0.0/tests/weston-test.c)
- [pointer-test.c](https://gitlab.freedesktop.org/wayland/weston/-/blob/13.0.0/tests/pointer-test.c)

This protocol is explicitly internal to Weston testing; its XML warns that the
test module should never be installed. The packaged Weston runtime normally
does not include that test module. Building and loading it requires a
Weston-version-matched source build and must remain confined to a disposable
test compositor.

Weston's VNC backend also provides remote pointer input without physical
devices, but its documented implementation requires PAM authentication. The
test avoids changing PAM configuration or opening an unauthenticated VNC
listener.

## CHOSDM test approach

`tests/wayland-input.sh` uses a private Xvfb display and starts Weston with its
X11 backend. Xvfb is a virtual X server, and `xdotool` sends deterministic X
Test Extension pointer events to the Weston window. Weston translates those
events into Wayland seat events for the CHOSDM client. No physical display or
mouse is used.

This is separate from the existing pure headless-backend smoke test. Both
exercise generic Weston/Wayland behavior, not ChromeOS Ash.

The interactive script:

1. Builds the client in a temporary directory.
2. Starts a private Xvfb display and a private Weston Wayland socket.
3. Starts the client with input tracing enabled and waits for its surface to be
   configured and committed.
4. Moves the virtual pointer into the centered test surface and clicks it.
5. Verifies the CHOSDM client received pointer events and wrote exactly one
   `terminal` activation to a temporary launch queue.
6. Moves the pointer outside the Weston output and verifies the client receives
   pointer leave.
7. Stops Weston and verifies the existing client detects the closed connection
   and exits with status 1.
8. Restarts Weston and verifies a fresh smoke-test client can connect.

The click is proven to reach the CHOSDM surface by both its client-side event
trace and the activation entry written by its own pointer-button handler.
The test never launches Terminal or accesses `/usr/local/desktopmod`.

## Events covered

The interactive test injects and asserts these events:

- Pointer enter.
- Pointer motion.
- Primary button press.
- Primary button release.
- Pointer leave.

It does not inject or assert scroll/axis, right-click, double-click, keyboard,
touch, drag-and-drop, or app-launch behavior. The activation is only a test
queue write. The client does not automatically reconnect: the recovery check
starts a new client after restarting Weston.

## Run locally

On Ubuntu 24.04, install the packages used by CI:

```sh
sudo apt-get update
sudo apt-get install -y \
  build-essential libwayland-bin libwayland-dev pkg-config \
  wayland-protocols weston xdotool xvfb
bash tests/wayland-headless.sh
bash tests/wayland-input.sh
```

The scripts create unique temporary directories, runtime sockets, and X display
numbers. They track and stop only the Weston, Xvfb, and client processes they
start. Set `CHOSDM_WAYLAND_ARTIFACTS` to retain logs; CI uploads those logs when
either test fails.

## What this does not prove

Neither Weston test represents Ash, Exo, ChromeOS desktop stacking, wallpaper
surface roles, ChromeOS application launching, or native desktop icons.
Weston's X11 backend and synthetic X events are only a generic way to exercise
the client's Wayland pointer callbacks.
