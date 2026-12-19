NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mtail-call -mextended-const -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

SRCS := src/panicoverride.nim src/sellmeier.nim src/aspheric.nim src/lens_systems.nim src/main.nim src/optics_simd.c src/optics_hints.wat
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --exceptions:goto --threads:off --tlsEmulation:off \
		--noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/optics_simd.c -o obj/optics_simd.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -std=c11 -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all obj/*.o -o obj/nim_part.wasm
	$(WASM_TOOLS) parse src/optics_hints.wat -o obj/optics_hints.wasm
	$(WASM_MERGE) --all-features obj/nim_part.wasm env obj/optics_hints.wasm env -o $(TARGET)
	rm -rf .nimcache obj

clean:
	rm -rf .nimcache obj $(TARGET)
