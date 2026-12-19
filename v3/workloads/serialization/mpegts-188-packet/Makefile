NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=262144u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0

CFLAGS := --target=wasm32 -Oz \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj/ts_ring.wasm: src/ts_ring.wat
	mkdir -p obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): Makefile src/main.nim src/panicoverride.nim src/mpegts_simd.c src/ts_ring.wat
	rm -rf .nimcache obj
	mkdir -p obj
	$(WASM_TOOLS) parse src/ts_ring.wat -o obj/ts_ring.wasm
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off \
		--noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/mpegts_simd.c -o obj/mpegts_simd.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all obj/*.o -o obj/nim_part.wasm
	$(WASM_MERGE) --enable-simd --enable-relaxed-simd --enable-multimemory --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals \
		--enable-multivalue --enable-reference-types \
		obj/nim_part.wasm env obj/ts_ring.wasm env -o $(TARGET)
	rm -rf .nimcache obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf .nimcache obj $(TARGET)
