#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <wayland-client.h>

#include "xdg-shell-client-protocol.h"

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

static void queue_activation(void) {
  const char *prefix = getenv("DESKTOPMOD_PREFIX");
  if (!prefix || !*prefix) {
    prefix = "/usr/local/desktopmod";
  }

  char path[512];
  snprintf(path, sizeof(path), "%s/logs/launch.queue", prefix);
  int fd = open(path, O_WRONLY | O_APPEND | O_CREAT, 0644);
  if (fd < 0) {
    fprintf(stderr, "desktopmod-icon: cannot open %s: %s\n", path, strerror(errno));
    return;
  }

  if (write(fd, "terminal\n", 9) != 9) {
    fprintf(stderr, "desktopmod-icon: cannot queue terminal activation\n");
  }
  close(fd);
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
  struct wl_buffer *buffer = wl_shm_pool_create_buffer(
      pool, 0, ICON_WIDTH, ICON_HEIGHT, ICON_WIDTH * 4, WL_SHM_FORMAT_ARGB8888);
  wl_shm_pool_destroy(pool);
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
}

static void pointer_leave(void *data, struct wl_pointer *wl_pointer, uint32_t serial,
                          struct wl_surface *wl_surface) {
  (void)data;
  (void)wl_pointer;
  (void)serial;
  (void)wl_surface;
}

static void pointer_motion(void *data, struct wl_pointer *wl_pointer, uint32_t time,
                           wl_fixed_t surface_x, wl_fixed_t surface_y) {
  (void)data;
  (void)wl_pointer;
  (void)time;
  (void)surface_x;
  (void)surface_y;
}

static void pointer_button(void *data, struct wl_pointer *wl_pointer, uint32_t serial,
                           uint32_t time, uint32_t button, uint32_t state) {
  (void)data;
  (void)wl_pointer;
  (void)serial;
  (void)time;
  if (button == 272 && state == WL_POINTER_BUTTON_STATE_RELEASED) {
    queue_activation();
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
  if (strcmp(interface, wl_compositor_interface.name) == 0) {
    compositor = wl_registry_bind(registry, name, &wl_compositor_interface, 4);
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

int main(void) {
  display = wl_display_connect(NULL);
  if (!display) {
    fprintf(stderr, "desktopmod-icon: cannot connect to Wayland display\n");
    return 1;
  }

  struct wl_registry *registry = wl_display_get_registry(display);
  wl_registry_add_listener(registry, &registry_listener, NULL);
  wl_display_roundtrip(display);

  if (!compositor || !shm || !xdg_wm_base) {
    fprintf(stderr, "desktopmod-icon: missing compositor, shm, or xdg-shell\n");
    return 1;
  }

  surface = wl_compositor_create_surface(compositor);
  xdg_surface = xdg_wm_base_get_xdg_surface(xdg_wm_base, surface);
  xdg_surface_add_listener(xdg_surface, &xdg_surface_listener, NULL);
  toplevel = xdg_surface_get_toplevel(xdg_surface);
  xdg_toplevel_add_listener(toplevel, &toplevel_listener, NULL);
  xdg_toplevel_set_title(toplevel, "Terminal");
  xdg_toplevel_set_app_id(toplevel, "org.linux-philippines.chosdm.terminal");
  xdg_toplevel_set_min_size(toplevel, ICON_WIDTH, ICON_HEIGHT);
  wl_surface_commit(surface);

  struct wl_buffer *buffer = create_buffer();
  if (!buffer) {
    return 1;
  }

  while (wl_display_dispatch(display) != -1) {
    if (configured) {
      wl_surface_attach(surface, buffer, 0, 0);
      wl_surface_damage_buffer(surface, 0, 0, ICON_WIDTH, ICON_HEIGHT);
      wl_surface_commit(surface);
      configured = 0;
    }
  }

  wl_buffer_destroy(buffer);
  munmap(pixels, pixel_bytes);
  return 0;
}
