CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const \
          -mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
          -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' -DGLORP_HEAP_BYTES=8388608u

LDFLAGS := --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/scenes.o obj/convolution.o obj/arrangement.o obj/main.o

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

obj/scenes.o: src/scenes.c src/minkowski.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/convolution.o: src/convolution.c src/minkowski.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/arrangement.o: src/arrangement.c src/minkowski.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/minkowski.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/minkowski_exn.wasm: src/minkowski_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/minkowski_exn.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/minkowski_exn.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
