CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/linalg_simd.o obj/jacobi_svd.o obj/cur_decomp.o obj/main.o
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

obj/linalg_simd.o: src/linalg_simd.c src/cur.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/jacobi_svd.o: src/jacobi_svd.c src/cur.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/cur_decomp.o: src/cur_decomp.c src/cur.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/cur.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj
	wasm-tools validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
