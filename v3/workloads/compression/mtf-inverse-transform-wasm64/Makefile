CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm64 -O3 -mcpu=mvp -fno-builtin -nostdlib -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic

SRCS := src/main.c src/mtf.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/mtf.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $(TARGET)

clean:
	rm -f $(TARGET) *.o
