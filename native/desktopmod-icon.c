#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/types.h>
#include <unistd.h>
#include <wayland-client.h>

#include "xdg-shell-protocol.h"

#ifndef MAP_FAILED
#define MAP_FAILED ((void *)-1)
#endif

#define ICON_WIDTH 96
#define ICON_HEIGHT 96

static struct wl_display *display;
static struct wl_compositor *compositor;
static struct wl_shm *shm;
static struct wl_seat *seat;
static struct wl_pointer *pointer;
static struct xdg_wm_base *xdg_wm_base;
static struct wl_surface *surface;
static struct xdg_surface *xdg_surface;
static struct xdg_toplevel *toplevel;
static uint32_t *pixels;
static size_t pixel_bytes;
static int configured;
static uint32_t compositor_version;
static int probe_mode;
static int preview_mode;
static int role_test_window_mode;
static int smoke_test_mode;
static int pointer_inside;
static int left_button_pressed;
static int has_aura_shell;
static int has_remote_shell_v1;
static int has_remote_shell_v2;
static int seat_has_pointer;
static int seat_has_keyboard;
static int seat_has_touch;

static int input_trace_enabled(void) {
  const char *enabled = getenv("DESKTOPMOD_WAYLAND_INPUT_TRACE");
  return enabled && strcmp(enabled, "1") == 0;
}

static void input_trace(const char *event) {
  if (input_trace_enabled()) {
    fprintf(stderr, "input: %s\n", event);
  }
}

static void queue_activation(void) {
  const char *prefix = getenv("DESKTOPMOD_PREFIX");
  if (!prefix || !*prefix) {
    prefix = "/usr/local/desktopmod";
  }

  char path[512];
  int path_length = snprintf(path, sizeof(path), "%s/logs/launch.queue", prefix);
  if (path_length < 0 || (size_t)path_length >= sizeof(path)) {
    fprintf(stderr, "desktopmod-icon: launch queue path is too long\n");
    return;
  }
  int fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
  if (fd < 0) {
    fprintf(stderr, "desktopmod-icon: cannot open %s: %s\n", path, strerror(errno));
    return;
  }

  const char activation[] = "terminal\n";
  size_t written = 0;
  while (written < sizeof(activation) - 1) {
    ssize_t result = write(fd, activation + written, sizeof(activation) - 1 - written);
    if (result < 0 && errno == EINTR) {
      continue;
    }
    if (result <= 0) {
      fprintf(stderr, "desktopmod-icon: cannot queue terminal activation: %s\n",
              strerror(errno));
      break;
    }
    written += (size_t)result;
  }
  if (close(fd) < 0) {
    fprintf(stderr, "desktopmod-icon: cannot close launch queue: %s\n", strerror(errno));
  }
}

static void set_pixel(int x, int y, uint32_t color) {
  if (x >= 0 && x < ICON_WIDTH && y >= 0 && y < ICON_HEIGHT) {
    pixels[y * ICON_WIDTH + x] = color;
  }
}

static void draw_icon(void) {
  const uint32_t background = 0xff172033;
  const uint32_t border = 0xff7dd3fc;
  const uint32_t terminal = 0xff22c55e;
  const uint32_t cursor = 0xffe2e8f0;

  for (int y = 0; y < ICON_HEIGHT; y++) {
    for (int x = 0; x < ICON_WIDTH; x++) {
      uint32_t color = background;
      if (x < 2 || y < 2 || x >= ICON_WIDTH - 2 || y >= ICON_HEIGHT - 2) {
        color = border;
      }
      set_pixel(x, y, color);
    }
  }

  for (int y = 25; y <= 70; y++) {
    for (int x = 18; x <= 78; x++) {
      set_pixel(x, y, y == 25 || y == 70 || x == 18 || x == 78 ? 0xff334155 : 0xff0f172a);
    }
  }

  for (int y = 40; y <= 42; y++) {
    for (int x = 29; x <= 34; x++) set_pixel(x, y, terminal);
  }
  for (int y = 43; y <= 48; y++) {
    for (int x = 34; x <= 36; x++) set_pixel(x, y, terminal);
  }
  for (int y = 49; y <= 51; y++) {
    for (int x = 29; x <= 34; x++) set_pixel(x, y, terminal);
  }

  for (int y = 50; y <= 55; y++) {
    for (int x = 45; x <= 47; x++) set_pixel(x, y, terminal);
  }
  for (int y = 56; y <= 61; y++) {
    for (int x = 45; x <= 47; x++) set_pixel(x, y, terminal);
  }
  for (int y = 61; y <= 63; y++) {
    for (int x = 45; x <= 54; x++) set_pixel(x, y, cursor);
  }
}

static struct wl_buffer *create_buffer(void) {
  pixel_bytes = ICON_WIDTH * ICON_HEIGHT * 4;
  int fd = memfd_create("chosdm-icon", MFD_CLOEXEC);
  if (fd < 0) {
    perror("memfd_create");
    return NULL;
  }
  if (ftruncate(fd, (off_t)pixel_bytes) < 0) {
    perror("ftruncate");
    close(fd);
    return NULL;
  }

  pixels = mmap(NULL, pixel_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
  if (pixels == MAP_FAILED) {
    perror("mmap");
    close(fd);
    return NULL;
  }

  draw_icon();
  struct wl_shm_pool *pool = wl_shm_create_pool(shm, fd, (int)pixel_bytes);
  close(fd);
  if (!pool) {
    fprintf(stderr, "desktopmod-icon: cannot create shared-memory pool\n");
    munmap(pixels, pixel_bytes);
    pixels = NULL;
    return NULL;
  }
  struct wl_buffer *buffer = wl_shm_pool_create_buffer(
      pool, 0, ICON_WIDTH, ICON_HEIGHT, ICON_WIDTH * 4, WL_SHM_FORMAT_ARGB8888);
  wl_shm_pool_destroy(pool);
  if (!buffer) {
    fprintf(stderr, "desktopmod-icon: cannot create Wayland buffer\n");
    munmap(pixels, pixel_bytes);
    pixels = NULL;
  }
  return buffer;
}

static void xdg_wm_base_ping(void *data, struct xdg_wm_base *wm_base, uint32_t serial) {
  (void)data;
  xdg_wm_base_pong(wm_base, serial);
}

static const struct xdg_wm_base_listener xdg_wm_base_listener = {
    .ping = xdg_wm_base_ping,
};

static void xdg_surface_configure(void *data, struct xdg_surface *xdg, uint32_t serial) {
  (void)data;
  xdg_surface_ack_configure(xdg, serial);
  configured = 1;
  input_trace("surface configured");
}

static const struct xdg_surface_listener xdg_surface_listener = {
    .configure = xdg_surface_configure,
};

static void toplevel_configure(void *data, struct xdg_toplevel *top, int32_t width,
                              int32_t height, struct wl_array *states) {
  (void)data;
  (void)top;
  (void)width;
  (void)height;
  (void)states;
}

static void toplevel_close(void *data, struct xdg_toplevel *top) {
  (void)data;
  (void)top;
  wl_display_disconnect(display);
  exit(0);
}

static const struct xdg_toplevel_listener toplevel_listener = {
    .configure = toplevel_configure,
    .close = toplevel_close,
};

static void pointer_enter(void *data, struct wl_pointer *wl_pointer, uint32_t serial,
                          struct wl_surface *wl_surface, wl_fixed_t surface_x,
                          wl_fixed_t surface_y) {
  (void)data;
  (void)wl_pointer;
  (void)serial;
  (void)wl_surface;
  (void)surface_x;
  (void)surface_y;
  pointer_inside = 1;
  input_trace("pointer enter");
}

static void pointer_leave(void *data, struct wl_pointer *wl_pointer, uint32_t serial,
                          struct wl_surface *wl_surface) {
  (void)data;
  (void)wl_pointer;
  (void)serial;
  (void)wl_surface;
  pointer_inside = 0;
  input_trace("pointer leave");
}

static void pointer_motion(void *data, struct wl_pointer *wl_pointer, uint32_t time,
                           wl_fixed_t surface_x, wl_fixed_t surface_y) {
  (void)data;
  (void)wl_pointer;
  (void)time;
  (void)surface_x;
  (void)surface_y;
  input_trace("pointer motion");
}

static void pointer_button(void *data, struct wl_pointer *wl_pointer, uint32_t serial,
                           uint32_t time, uint32_t button, uint32_t state) {
  (void)data;
  (void)wl_pointer;
  (void)serial;
  (void)time;
  if (input_trace_enabled()) {
    fprintf(stderr, "input: pointer button=%u state=%s\n", button,
            state == WL_POINTER_BUTTON_STATE_PRESSED ? "pressed" : "released");
  }
  if (button == 272) {
    if (state == WL_POINTER_BUTTON_STATE_PRESSED) {
      left_button_pressed = pointer_inside;
    } else {
      if (left_button_pressed && pointer_inside && !role_test_window_mode) {
        queue_activation();
      }
      left_button_pressed = 0;
    }
  }
}

static void pointer_axis(void *data, struct wl_pointer *wl_pointer, uint32_t time,
                         uint32_t axis, wl_fixed_t value) {
  (void)data;
  (void)wl_pointer;
  (void)time;
  (void)axis;
  (void)value;
}

static const struct wl_pointer_listener pointer_listener = {
    .enter = pointer_enter,
    .leave = pointer_leave,
    .motion = pointer_motion,
    .button = pointer_button,
    .axis = pointer_axis,
};

static void seat_capabilities(void *data, struct wl_seat *wl_seat, uint32_t capabilities) {
  (void)data;
  (void)wl_seat;
  seat_has_pointer = (capabilities & WL_SEAT_CAPABILITY_POINTER) != 0;
  seat_has_keyboard = (capabilities & WL_SEAT_CAPABILITY_KEYBOARD) != 0;
  seat_has_touch = (capabilities & WL_SEAT_CAPABILITY_TOUCH) != 0;
  if ((capabilities & WL_SEAT_CAPABILITY_POINTER) && !pointer) {
    pointer = wl_seat_get_pointer(wl_seat);
    wl_pointer_add_listener(pointer, &pointer_listener, NULL);
  } else if (!(capabilities & WL_SEAT_CAPABILITY_POINTER) && pointer) {
    wl_pointer_destroy(pointer);
    pointer = NULL;
  }
}

static void seat_name(void *data, struct wl_seat *wl_seat, const char *name) {
  (void)data;
  (void)wl_seat;
  (void)name;
}

static const struct wl_seat_listener seat_listener = {
    .capabilities = seat_capabilities,
    .name = seat_name,
};

static void registry_global(void *data, struct wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t version) {
  (void)data;
  if (strcmp(interface, "zaura_shell") == 0) {
    has_aura_shell = 1;
  } else if (strcmp(interface, "zcr_remote_shell_v1") == 0) {
    has_remote_shell_v1 = 1;
  } else if (strcmp(interface, "zcr_remote_shell_v2") == 0) {
    has_remote_shell_v2 = 1;
  }
  if (probe_mode) {
    printf("global name=%u interface=%s version=%u\n", name, interface, version);
  }
  if (strcmp(interface, wl_compositor_interface.name) == 0) {
    compositor_version = version < 4 ? version : 4;
    compositor = wl_registry_bind(registry, name, &wl_compositor_interface, compositor_version);
  } else if (strcmp(interface, wl_shm_interface.name) == 0) {
    shm = wl_registry_bind(registry, name, &wl_shm_interface, 1);
  } else if (strcmp(interface, xdg_wm_base_interface.name) == 0) {
    xdg_wm_base = wl_registry_bind(registry, name, &xdg_wm_base_interface, 1);
    xdg_wm_base_add_listener(xdg_wm_base, &xdg_wm_base_listener, NULL);
  } else if (strcmp(interface, wl_seat_interface.name) == 0) {
    seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
    wl_seat_add_listener(seat, &seat_listener, NULL);
  }
  (void)version;
}

static void registry_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
  (void)data;
  (void)registry;
  (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = registry_global,
    .global_remove = registry_global_remove,
};

int main(int argc, char **argv) {
  if (argc == 2 && strcmp(argv[1], "--probe") == 0) {
    probe_mode = 1;
  } else if (argc == 2 && strcmp(argv[1], "--window-preview") == 0) {
    preview_mode = 1;
  } else if (argc == 2 && strcmp(argv[1], "--xdg-role-test") == 0) {
    role_test_window_mode = 1;
  } else if (argc == 2 && strcmp(argv[1], "--smoke-test") == 0) {
    smoke_test_mode = 1;
  } else {
    fprintf(stderr,
            "This client cannot create ChromeOS desktop icons.\n"
            "Use --probe to inspect Wayland protocols, --smoke-test to create\n"
            "and render an ordinary surface, or --window-preview to leave an\n"
            "ordinary application window open. --xdg-role-test leaves an\n"
            "explicitly labeled ordinary xdg window open for manual role tests;\n"
            "it never launches an app or writes the launch queue.\n");
    return 2;
  }

  display = wl_display_connect(NULL);
  if (!display) {
    fprintf(stderr, "desktopmod-icon: cannot connect to Wayland display\n");
    return 1;
  }

  struct wl_registry *registry = wl_display_get_registry(display);
  if (!registry) {
    fprintf(stderr, "desktopmod-icon: cannot get Wayland registry\n");
    wl_display_disconnect(display);
    return 1;
  }
  wl_registry_add_listener(registry, &registry_listener, NULL);
  if (wl_display_roundtrip(display) < 0 || wl_display_roundtrip(display) < 0) {
    fprintf(stderr, "desktopmod-icon: Wayland registry roundtrip failed\n");
    wl_display_disconnect(display);
    return 1;
  }

  if (probe_mode) {
    printf("\nProbe context:\n");
    printf("  uid=%lu euid=%lu\n", (unsigned long)getuid(), (unsigned long)geteuid());
    printf("  XDG_RUNTIME_DIR=%s\n", getenv("XDG_RUNTIME_DIR") ?: "(unset)");
    printf("  WAYLAND_DISPLAY=%s\n", getenv("WAYLAND_DISPLAY") ?: "(unset; libwayland default)");
    printf("  connection=established\n");
    printf("\nWayland bind results:\n");
    printf("  wl_compositor=%s\n", compositor ? "bound" : "not bound");
    printf("  wl_shm=%s\n", shm ? "bound" : "not bound");
    printf("  xdg_wm_base=%s\n", xdg_wm_base ? "bound" : "not bound");
    printf("  wl_seat=%s\n", seat ? "bound" : "not bound");
    printf("  seat pointer=%s keyboard=%s touch=%s\n",
           seat_has_pointer ? "advertised" : "not advertised",
           seat_has_keyboard ? "advertised" : "not advertised",
           seat_has_touch ? "advertised" : "not advertised");
    printf("\nChromeOS-specific globals (advertisement only):\n");
    printf("  zaura_shell=%s; not bound by this probe\n",
           has_aura_shell ? "advertised" : "not advertised");
    printf("  zcr_remote_shell_v1=%s; not bound by this probe\n",
           has_remote_shell_v1 ? "advertised" : "not advertised");
    printf("  zcr_remote_shell_v2=%s; not bound by this probe\n",
           has_remote_shell_v2 ? "advertised" : "not advertised");
    printf("\nInterpretation: global advertisement and basic bind results do not "
           "prove authorization for private requests, Ash container placement, "
           "stacking, or desktop input behavior.\n");
    printf("Surface creation: none; desktop-layer capability: NOT ESTABLISHED\n");
    wl_registry_destroy(registry);
    wl_display_disconnect(display);
    return 0;
  }

  if (preview_mode) {
    fprintf(stderr,
            "desktopmod-icon: opening an ordinary xdg_toplevel window; "
            "this is not a desktop icon surface\n");
  }
  if (role_test_window_mode) {
    fprintf(stderr,
            "desktopmod-icon: opening an ordinary xdg_toplevel for diagnostics; "
            "this cannot prove wallpaper integration and has no launch action\n");
  }

  if (!compositor || !shm || !xdg_wm_base) {
    fprintf(stderr, "desktopmod-icon: missing compositor, shm, or xdg-shell\n");
    wl_display_disconnect(display);
    return 1;
  }
  if (!seat || !pointer) {
    if (!smoke_test_mode) {
      fprintf(stderr, "desktopmod-icon: compositor did not provide pointer input\n");
      wl_display_disconnect(display);
      return 1;
    }
    fprintf(stderr,
            "desktopmod-icon: compositor has no pointer capability; "
            "input handling test is skipped\n");
  } else {
    fprintf(stderr, "desktopmod-icon: pointer capability found and listener registered\n");
  }

  surface = wl_compositor_create_surface(compositor);
  if (!surface) {
    fprintf(stderr, "desktopmod-icon: cannot create Wayland surface\n");
    wl_display_disconnect(display);
    return 1;
  }
  xdg_surface = xdg_wm_base_get_xdg_surface(xdg_wm_base, surface);
  if (!xdg_surface) {
    fprintf(stderr, "desktopmod-icon: compositor rejected xdg-surface\n");
    wl_display_disconnect(display);
    return 1;
  }
  xdg_surface_add_listener(xdg_surface, &xdg_surface_listener, NULL);
  toplevel = xdg_surface_get_toplevel(xdg_surface);
  if (!toplevel) {
    fprintf(stderr, "desktopmod-icon: compositor rejected xdg-toplevel\n");
    wl_display_disconnect(display);
    return 1;
  }
  xdg_toplevel_add_listener(toplevel, &toplevel_listener, NULL);
  xdg_toplevel_set_title(toplevel,
                         role_test_window_mode
                             ? "CHOSDM xdg-shell role test (ordinary window)"
                             : "Terminal");
  xdg_toplevel_set_app_id(
      toplevel, role_test_window_mode
                    ? "org.linux-philippines.chosdm.xdg-role-test"
                    : "org.linux-philippines.chosdm.terminal");
  xdg_toplevel_set_min_size(toplevel, ICON_WIDTH, ICON_HEIGHT);
  wl_surface_commit(surface);

  struct wl_buffer *buffer = create_buffer();
  if (!buffer) {
    wl_display_disconnect(display);
    return 1;
  }

  for (;;) {
    if (wl_display_dispatch(display) == -1) {
      fprintf(stderr, "desktopmod-icon: Wayland connection closed\n");
      break;
    }
    if (configured) {
      wl_surface_attach(surface, buffer, 0, 0);
      if (compositor_version >= 4) {
        wl_surface_damage_buffer(surface, 0, 0, ICON_WIDTH, ICON_HEIGHT);
      } else {
        wl_surface_damage(surface, 0, 0, ICON_WIDTH, ICON_HEIGHT);
      }
      wl_surface_commit(surface);
      configured = 0;
      input_trace("surface committed");
      if (smoke_test_mode) {
        if (wl_display_roundtrip(display) < 0) {
          fprintf(stderr, "desktopmod-icon: surface render roundtrip failed\n");
          break;
        }
        printf("Wayland connection: established\n");
        printf("Surface initialization: xdg_toplevel configured\n");
        printf("Rendering initialization: shared-memory buffer committed\n");
        printf("Input capability: %s\n",
               pointer ? "pointer listener registered" : "unavailable; skipped");
        wl_buffer_destroy(buffer);
        munmap(pixels, pixel_bytes);
        wl_display_disconnect(display);
        printf("Client disconnection: completed\n");
        return 0;
      }
    }
  }

  wl_buffer_destroy(buffer);
  munmap(pixels, pixel_bytes);
  wl_display_disconnect(display);
  return 1;
}
