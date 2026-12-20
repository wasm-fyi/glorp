NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1048576u \
	-DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
	-I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

SRCS := src/panicoverride.nim src/eos.nim src/muscl.nim src/hllc.nim src/scenarios.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --threads:off --tlsEmulation:off --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c $(XXHASH_DIR)/xxhash.c
	$(LD) -mwasm64 --no-entry --export=benchmark -z stack-size=262144 --gc-sections --strip-all *.o -o $(TARGET)
	$(WASM_OPT) --enable-memory64 --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-reference-types --enable-multivalue --enable-mutable-globals -Os $(TARGET) -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
