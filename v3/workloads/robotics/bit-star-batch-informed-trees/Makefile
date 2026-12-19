CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm32 -O3 -std=c11 -nostdlib \
          -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -mmultivalue -mreference-types -mmutable-globals \
          -DGLORP_HEAP_BYTES=2097152u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-function

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o \
        obj/kinematics.o obj/phs_sampler.o obj/planner.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kinematics.o: src/kinematics.c src/bitstar.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/phs_sampler.o: src/phs_sampler.c src/bitstar.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/planner.o: src/planner.c src/bitstar.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/bitstar.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--gc-sections --strip-all $(OBJS) -o $@

obj/bitstar_gc.wasm: src/bitstar_gc.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/bitstar_gc.wasm Makefile
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-tail-call \
		--enable-simd --enable-relaxed-simd --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals --enable-extended-const \
		obj/c_part.wasm env obj/bitstar_gc.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
