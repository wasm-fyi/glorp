NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/panicoverride.nim src/lz77_parse.nim src/tries.nim src/grid2d.nim src/main.nim src/lz_rsimd.c
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off \
		--noMain --compileOnly --nimcache:.nimcache -d:release -d:danger --opt:speed src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/lz_rsimd.c -o obj/lz_rsimd.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --export=benchmark --export-memory --gc-sections --strip-all obj/*.o -o $(TARGET)
	rm -rf .nimcache obj

clean:
	rm -rf .nimcache obj $(TARGET)
