CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm64 -O3 -mcpu=mvp -fno-builtin -nostdlib -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic

SRCS := src/main.c src/lz4.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/lz4.h src/corpus.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $(TARGET)

clean:
	rm -f $(TARGET)
