CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const \
          -mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

LDFLAGS := --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/tarjan.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/tarjan.o: src/tarjan.c src/tarjan.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/tarjan.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/tarjan_guard.wasm: src/tarjan_guard.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/tarjan_guard.wasm Makefile
	$(WASM_MERGE) --enable-exception-handling --enable-tail-call --enable-simd \
		--enable-relaxed-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-extended-const \
		--enable-reference-types --enable-multivalue --enable-mutable-globals \
		obj/core.wasm main obj/tarjan_guard.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
