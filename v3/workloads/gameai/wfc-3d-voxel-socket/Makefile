CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR  := ../../../../shared/wasm_shim
CJSON_DIR := ../../../../vendor/cJSON
XXH_DIR   := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 \
          -Wall -Wextra -Werror \
          -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(CJSON_DIR) -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/cJSON.o obj/xxhash.o \
        obj/catalog.o obj/sockets.o obj/propagator.o obj/wfc_grid.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cJSON.o: $(CJSON_DIR)/cJSON.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-sign-compare -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -Wno-unused-parameter -c $< -o $@

obj/catalog.o: src/catalog.c src/wfc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/sockets.o: src/sockets.c src/wfc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/propagator.o: src/propagator.c src/wfc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/wfc_grid.o: src/wfc_grid.c src/wfc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/wfc.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --export=benchmark --export=memory --export=wfc_propagate_inner \
		--allow-undefined --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/wfc_exn.wasm: src/wfc_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/wfc_exn.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/wfc_exn.wasm env \
		--enable-gc --enable-exception-handling --enable-reference-types \
		--enable-tail-call --enable-relaxed-simd --enable-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-multivalue --enable-mutable-globals -o $(TARGET)
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
