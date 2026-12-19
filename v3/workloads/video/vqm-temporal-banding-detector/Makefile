CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-fno-builtin -nostdlib -std=c11 -DNDEBUG \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' -DXXH_NO_XXH3 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/detector.o obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/detector.o: src/detector.c src/vqm.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/vqm.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory \
		--gc-sections --strip-all $(OBJS) -o $@

obj/vqm_bank.wasm: src/vqm_bank.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/vqm_bank.wasm Makefile
	$(WASM_MERGE) obj/c_part.wasm env obj/vqm_bank.wasm env \
		--enable-memory64 --enable-multimemory --enable-relaxed-simd --enable-simd \
		--enable-extended-const --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-multivalue --enable-mutable-globals \
		--enable-reference-types -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
