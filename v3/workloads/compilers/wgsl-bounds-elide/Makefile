CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/interval.o obj/bounds_pass.o obj/main.o obj/glorp_shim.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/interval.o: src/interval.c src/wgsl_ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/bounds_pass.o: src/bounds_pass.c src/wgsl_ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/wgsl_ir.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --export=benchmark --export=memory --allow-undefined --gc-sections --strip-all $(OBJS) -o $@

obj/wgsl_mm_rt.wasm: src/wgsl_mm_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/wgsl_mm_rt.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/wgsl_mm_rt.wasm wgsl_mm \
		--enable-extended-const --enable-multimemory --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-multivalue -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
