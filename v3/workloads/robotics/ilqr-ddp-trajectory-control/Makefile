CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
          -fno-builtin -nostdlib -std=c11 -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/dynamics.o obj/riccati_sweep.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/dynamics.o: src/dynamics.c src/ddp.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/riccati_sweep.o: src/riccati_sweep.c src/ddp.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/ddp.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --export=benchmark --export=memory \
		--allow-undefined --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/ddp_branch_hint.wasm: src/ddp_branch_hint.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/ddp_branch_hint.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/ddp_branch_hint.wasm env \
		--enable-memory64 --enable-relaxed-simd --enable-simd \
		--enable-extended-const --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-multivalue \
		--enable-reference-types --enable-mutable-globals -o $(TARGET)
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
