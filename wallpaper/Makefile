PROTOCOLS := $(shell pkg-config --variable=pkgdatadir wayland-protocols)
LAYER := /usr/share/wlr-protocols/unstable/wlr-layer-shell-unstable-v1.xml
CFLAGS ?= -O2 -Wall -Wextra
BIN := ../common/home/.local/bin/deep-wallpaper
GENERATED := viewporter-client-protocol.h viewporter-protocol.c wlr-layer-shell-unstable-v1-client-protocol.h \
	wlr-layer-shell-unstable-v1-protocol.c xdg-shell-protocol.c

$(BIN): deep-wallpaper.c sky.h stars.h heavens.h appearance.h $(GENERATED)
	$(CC) $(CFLAGS) -o $@ deep-wallpaper.c viewporter-protocol.c wlr-layer-shell-unstable-v1-protocol.c xdg-shell-protocol.c \
		$(shell pkg-config --cflags --libs wayland-client wayland-egl egl glesv2) -lm

viewporter-client-protocol.h: $(PROTOCOLS)/stable/viewporter/viewporter.xml
	wayland-scanner client-header $< $@
viewporter-protocol.c: $(PROTOCOLS)/stable/viewporter/viewporter.xml
	wayland-scanner private-code $< $@
wlr-layer-shell-unstable-v1-client-protocol.h: $(LAYER)
	wayland-scanner client-header $< $@
wlr-layer-shell-unstable-v1-protocol.c: $(LAYER)
	wayland-scanner private-code $< $@
xdg-shell-protocol.c: $(PROTOCOLS)/stable/xdg-shell/xdg-shell.xml
	wayland-scanner private-code $< $@

clean:
	rm -f $(BIN) $(GENERATED)
