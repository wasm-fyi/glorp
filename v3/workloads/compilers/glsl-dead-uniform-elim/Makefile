CC := /opt/homebrew/opt/llvm@18/bin/clang
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

C_OBJS := obj/glorp_shim.o obj/xxhash.o obj/shader_pass.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/shader_pass.o: src/shader_pass.c src/shader_ir.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/shader_ir.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(C_OBJS) -o $@

obj/liveness_v3.wasm: src/liveness_v3.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/liveness_v3.wasm
	$(WASM_MERGE) --all-features \
		obj/c_part.wasm env obj/liveness_v3.wasm env -o $@

clean:
	rm -rf obj $(TARGET)
