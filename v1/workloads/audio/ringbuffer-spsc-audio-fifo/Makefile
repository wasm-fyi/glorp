CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -Os -mcpu=mvp -fno-builtin -nostdlib -Wall -Wextra -Werror -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark

SRCS := src/spsc_fifo.c src/main.c ../../../../shared/wasm_shim/glorp_shim.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/spsc_fifo.h Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $(TARGET)

clean:
	rm -f $(TARGET)
