LDC := ldc2
CC  := /opt/homebrew/opt/llvm@20/bin/clang
LD  := wasm-ld

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint,+extended-const \
          --release --boundscheck=off -O3
CFLAGS := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -nostdlib -DGLORP_HEAP_BYTES=4194304 \
          -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
          -I../../../../vendor/BLAKE3/c \
          -DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 \
          -DBLAKE3_NO_AVX512 -DBLAKE3_USE_NEON=0

DSRCS := src/fe25519.d src/sc25519.d src/ristretto255.d src/bulletproofs.d src/main.d
SHIM_C := ../../../../shared/wasm_shim/glorp_shim.c
B3_SRCS := ../../../../vendor/BLAKE3/c/blake3.c \
           ../../../../vendor/BLAKE3/c/blake3_dispatch.c \
           ../../../../vendor/BLAKE3/c/blake3_portable.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=bp_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c src/rt_builtins.c -o rt_builtins.o
	$(CC) $(CFLAGS) -c $(SHIM_C) -o glorp_shim.o
	$(CC) $(CFLAGS) -c ../../../../vendor/BLAKE3/c/blake3.c -o blake3.o
	$(CC) $(CFLAGS) -c ../../../../vendor/BLAKE3/c/blake3_dispatch.c -o blake3_dispatch.o
	$(CC) $(CFLAGS) -c ../../../../vendor/BLAKE3/c/blake3_portable.c -o blake3_portable.o
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -z stack-size=1048576 -o $(TARGET) \
		bp_d.o rt_builtins.o glorp_shim.o blake3.o blake3_dispatch.o blake3_portable.o
	rm -f bp_d.o rt_builtins.o glorp_shim.o blake3.o blake3_dispatch.o blake3_portable.o
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -f $(TARGET) bp_d.o glorp_shim.o blake3.o blake3_dispatch.o blake3_portable.o
