LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := wasm-ld
WASM_OPT := wasm-opt

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint --release --boundscheck=off -Os
CFLAGS := --target=wasm64 -Os -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib -DGLORP_HEAP_BYTES=8388608 -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include -I../../../../vendor/lz4/lib -I../../../../vendor/xxHash

DSRCS := src/orc_types.d src/protobuf.d src/rlev2.d src/bloom.d src/orc_chunk.d src/stripe.d src/reader.d src/main.d
SHIM_C := ../../../../shared/wasm_shim/glorp_shim.c
LZ4_C := ../../../../vendor/lz4/lib/lz4.c
XXH_C := ../../../../vendor/xxHash/xxhash.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) Makefile
	$(LDC) $(DFLAGS) -c -of=orc_d.o $(DSRCS)
	$(CC) $(CFLAGS) -c $(SHIM_C) -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(LZ4_C) -o lz4.o
	$(CC) $(CFLAGS) -c $(XXH_C) -o xxhash.o
	$(LD) -mwasm64 --no-entry --export=benchmark --strip-all -o $(TARGET) orc_d.o glorp_shim.o lz4.o xxhash.o
	$(WASM_OPT) --enable-memory64 --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue -Os $(TARGET) -o $(TARGET)
	rm -f orc_d.o glorp_shim.o lz4.o xxhash.o

clean:
	rm -f $(TARGET) orc_d.o glorp_shim.o lz4.o xxhash.o
