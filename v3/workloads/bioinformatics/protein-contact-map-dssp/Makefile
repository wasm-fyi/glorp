LDC := ldc2
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O2
CFLAGS := --target=wasm64 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304ULL \
          -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

DSRCS := src/vec3.d src/backbone.d src/dssp.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/dssp_d.o: $(DSRCS) | obj
	$(LDC) $(DFLAGS) -c -of=$@ $(DSRCS)

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/wasm64_rt.o: src/wasm64_rt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): obj/dssp_d.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/wasm64_rt.o Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory --gc-sections --strip-all \
		obj/dssp_d.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/wasm64_rt.o -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
