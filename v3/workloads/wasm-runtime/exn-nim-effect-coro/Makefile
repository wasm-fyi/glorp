NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 -mtail-call -mmultivalue -mreference-types \
	-mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

SRCS := src/panicoverride.nim src/effects.nim src/main.nim src/effect_rt.wat
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off \
		--noMain --compileOnly --nimcache:.nimcache -d:danger --opt:speed src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --export-table --growable-table --gc-sections --strip-all obj/*.o -o obj/nim_part.wasm
	$(WASM_TOOLS) parse src/effect_rt.wat -o obj/effect_rt.wasm
	$(WASM_MERGE) --all-features obj/nim_part.wasm env obj/effect_rt.wasm env -o $(TARGET)
	rm -rf .nimcache obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf .nimcache obj $(TARGET)
