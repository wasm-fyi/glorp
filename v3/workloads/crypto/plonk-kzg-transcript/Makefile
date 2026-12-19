CC := /opt/homebrew/opt/llvm@18/bin/clang
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -fno-builtin -nostdlib -std=c11 \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM -DXXH_NO_XXH3 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/xxhash.o obj/bn254_field.o obj/bn254_curve.o \
        obj/keccak_merlin.o obj/plonk.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wall -Wextra -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/bn254_field.o: src/bn254_field.c src/bn254_field.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/bn254_curve.o: src/bn254_curve.c src/bn254_curve.h src/bn254_field.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/keccak_merlin.o: src/keccak_merlin.c src/keccak_merlin.h src/bn254_curve.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/plonk.o: src/plonk.c src/plonk.h src/keccak_merlin.h src/bn254_curve.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/plonk.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		-z stack-size=524288 --gc-sections --strip-all $(OBJS) -o $@

obj/plonk_mm.wasm: src/plonk_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/plonk_mm.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/plonk_mm.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
