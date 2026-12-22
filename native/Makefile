.PHONY: all clean

PREFIX ?= /usr/local/desktopmod
WAYLAND_SCANNER ?= wayland-scanner
WAYLAND_PROTOCOLS_DIR ?= /usr/share/wayland-protocols
CC ?= cc
PKG_CONFIG ?= pkg-config

CFLAGS ?= -O2 -Wall -Wextra
CFLAGS += $(shell $(PKG_CONFIG) --cflags wayland-client)
LIBS := $(shell $(PKG_CONFIG) --libs wayland-client)

all: desktopmod-icon

xdg-shell-protocol.h:
	$(WAYLAND_SCANNER) client-header $(WAYLAND_PROTOCOLS_DIR)/stable/xdg-shell/xdg-shell.xml $@

xdg-shell-protocol.c:
	$(WAYLAND_SCANNER) private-code $(WAYLAND_PROTOCOLS_DIR)/stable/xdg-shell/xdg-shell.xml $@

xdg-shell-protocol.o: xdg-shell-protocol.c xdg-shell-protocol.h
	$(CC) $(CFLAGS) -c $< -o $@

desktopmod-icon: desktopmod-icon.c xdg-shell-protocol.h xdg-shell-protocol.o
	$(CC) $(CFLAGS) desktopmod-icon.c xdg-shell-protocol.o $(LIBS) -o $@

install: desktopmod-icon
	install -d "$(DESTDIR)$(PREFIX)/bin"
	install -m 0755 desktopmod-icon "$(DESTDIR)$(PREFIX)/bin/desktopmod-icon"

clean:
	rm -f desktopmod-icon xdg-shell-protocol.c xdg-shell-protocol.h xdg-shell-protocol.o
