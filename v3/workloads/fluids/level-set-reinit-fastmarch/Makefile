CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
STB_DIR := ../../../../vendor/stb
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -std=c11 -O3 -msimd128 -mrelaxed-simd -mmultivalue \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib -Wall -Wextra \
          -DGLORP_HEAP_BYTES=8388608u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(STB_DIR) -I$(XXHASH_DIR)

OBJS := obj/weno5_hj.o obj/sussman_fmm.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/weno5_hj.o: src/weno5_hj.c src/ls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sussman_fmm.o: src/sussman_fmm.c src/ls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/ls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -c $< -o $@

obj/core.wasm: $(OBJS)
	$(CC) --target=wasm32 -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--export=memory \
		-Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/ls_exn_mm.wasm: src/ls_exn_mm.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/ls_exn_mm.wasm Makefile
	wasm-merge obj/core.wasm main obj/ls_exn_mm.wasm env \
		--enable-simd --enable-relaxed-simd --enable-multimemory \
		--enable-exception-handling --enable-multivalue \
		--enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-extended-const \
		-o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
