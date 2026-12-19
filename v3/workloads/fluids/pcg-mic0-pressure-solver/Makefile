CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
STB_DIR := ../../../../vendor/stb
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -std=c11 -O3 -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -Wall -Wextra \
          -DGLORP_HEAP_BYTES=8388608u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(STB_DIR) -I$(XXHASH_DIR)

OBJS := obj/mic0_precon.o obj/pcg_solver.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/mic0_precon.o: src/mic0_precon.c src/mic0_grid.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/pcg_solver.o: src/pcg_solver.c src/mic0_grid.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/mic0_grid.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(CC) --target=wasm64 -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark \
		-Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
