CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib \
          -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic

SRCS := src/conv2d.c src/main.c

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) src/conv2d.h
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -o $@

clean:
	rm -f out.wasm
