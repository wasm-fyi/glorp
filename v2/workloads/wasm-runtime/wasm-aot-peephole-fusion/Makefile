NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u \
	-DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
	-Isrc -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

SRCS := src/panicoverride.nim src/wasm_ir.nim src/dag_matcher.nim src/peephole_passes.nim src/corpus.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache *.o
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --threads:off --tlsEmulation:off -d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_math_fmt.c $(XXHASH_DIR)/xxhash.c
	$(LD) --no-entry --export=benchmark -z stack-size=65536 --gc-sections --strip-all *.o -o $(TARGET)
	$(WASM_OPT) --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types --enable-multivalue --enable-mutable-globals -Os $(TARGET) -o $(TARGET)
	rm -rf .nimcache *.o

clean:
	rm -rf .nimcache *.o $(TARGET)
