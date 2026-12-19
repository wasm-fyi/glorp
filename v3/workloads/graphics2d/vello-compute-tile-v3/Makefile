CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
QOI_DIR := ../../../../vendor/qoi

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory -mextended-const \
	-msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib -std=c11 \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(QOI_DIR)

C_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
          obj/scene.o obj/flatten.o obj/tile_strip.o obj/coarse.o obj/fine.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/scene.o: src/scene.c src/vello.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/flatten.o: src/flatten.c src/vello.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/tile_strip.o: src/tile_strip.c src/vello.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/coarse.o: src/coarse.c src/vello.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/fine.o: src/fine.c src/vello.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/vello.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-function -c $< -o $@

obj/core.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(C_OBJS) -o $@

obj/strip_hints.wasm: src/strip_hints.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/strip_hints.wasm
	$(WASM_MERGE) --all-features obj/core.wasm env obj/strip_hints.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
