NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -Os -mnontrapping-fptoint -mmultivalue -mreference-types \
	-mbulk-memory -msign-ext -fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

SRCS := src/panicoverride.nim src/treasury_types.nim src/zba_pool.nim src/main.nim src/zba_exn.wat
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --threads:off --tlsEmulation:off \
		-d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size --checks:off src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all obj/*.o -o obj/nim_part.wasm
	$(WASM_TOOLS) parse src/zba_exn.wat -o obj/zba_exn.wasm
	$(WASM_MERGE) --all-features obj/nim_part.wasm env obj/zba_exn.wasm env -o $(TARGET)
	rm -rf .nimcache obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf .nimcache obj $(TARGET)
