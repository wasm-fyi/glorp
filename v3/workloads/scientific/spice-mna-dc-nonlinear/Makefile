CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
CJSON_DIR := ../../../../vendor/cJSON
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
	-msimd128 -mrelaxed-simd -mtail-call -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-fno-builtin -nostdlib -std=c11 \
	-DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(CJSON_DIR) -I$(XXH_DIR)

C_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/cJSON.o obj/xxhash.o \
          obj/sparse_lu.o obj/devices.o obj/newton.o obj/netlists.o obj/main.o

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
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sparse_lu.o: src/sparse_lu.c src/spice.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/devices.o: src/devices.c src/spice.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/newton.o: src/newton.c src/spice.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/netlists.o: src/netlists.c src/spice.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/spice.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(C_OBJS) -o $@

obj/mna_mem.wasm: src/mna_mem.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/mna_mem.wasm Makefile
	$(WASM_MERGE) --enable-multimemory --enable-exception-handling --enable-extended-const \
		--enable-simd --enable-relaxed-simd --enable-tail-call \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-multivalue --enable-reference-types \
		obj/c_part.wasm env obj/mna_mem.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
