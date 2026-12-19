CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

CFLAGS := --target=wasm32 -O3 -std=c11 -nostdlib \
          -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -mmultivalue -mreference-types -mmutable-globals \
          -DGLORP_HEAP_BYTES=8388608u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash \
          -Wall -Wextra -Wno-unused-function

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o \
        obj/factors.o obj/qr_elim.o obj/isam2.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/factors.o: src/factors.c src/isam2.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/qr_elim.o: src/qr_elim.c src/isam2.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/isam2.o: src/isam2.c src/isam2.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/isam2.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--gc-sections --strip-all $(OBJS) -o $@

obj/bayes_tree_gc.wasm: src/bayes_tree_gc.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/bayes_tree_gc.wasm Makefile
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-tail-call \
		--enable-simd --enable-relaxed-simd --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals --enable-extended-const \
		obj/c_part.wasm env obj/bayes_tree_gc.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
