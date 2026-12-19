CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -std=c11 -O3 -fwasm-exceptions -mmultivalue \
          -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory -msign-ext \
          -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib -Wall -Wextra \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

OBJS := obj/simple_solver.o obj/keps_model.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/simple_solver.o: src/simple_solver.c src/rans_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/keps_model.o: src/keps_model.c src/rans_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/rans_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -DXXH_NO_XXH3 -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--gc-sections --strip-all $(OBJS) -o $@

obj/rans_v3_rt.wasm: src/rans_v3_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/rans_v3_rt.wasm Makefile
	$(WASM_MERGE) --all-features obj/core.wasm env obj/rans_v3_rt.wasm env -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
