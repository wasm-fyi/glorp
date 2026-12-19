CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm32 -O3 -std=c11 -nostdlib \
          -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -mmultivalue -mreference-types -mmutable-globals \
          -DGLORP_HEAP_BYTES=4194304u \
          -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-function -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/sim_env.o obj/ekf_proposal.o obj/fastslam.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_DIR)/xxHash/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sim_env.o: src/sim_env.c src/fastslam.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ekf_proposal.o: src/ekf_proposal.c src/fastslam.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/fastslam.o: src/fastslam.c src/fastslam.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/fastslam.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--gc-sections --strip-all $(OBJS) -o $@

obj/fastslam_gc.wasm: src/fastslam_gc.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/fastslam_gc.wasm Makefile
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-tail-call \
		--enable-simd --enable-relaxed-simd --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals --enable-extended-const \
		obj/c_part.wasm env obj/fastslam_gc.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
