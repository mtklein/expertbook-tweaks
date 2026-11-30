CFLAGS ?= -O2 -Wall -Wextra
BIN := ../hosts/expertbook/home/.local/bin/clock-bridge

$(BIN): clock-bridge.c
	$(CC) $(CFLAGS) -o $@ $< $(shell pkg-config --cflags --libs libpipewire-0.3) -lm

clean:
	rm -f $(BIN)
