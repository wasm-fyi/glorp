CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
STB_DIR := ../../../../vendor/stb
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm64 -std=c11 -O3 -mextended-const \
          -msimd128 -mrelaxed-simd -mtail-call \
          -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -fno-builtin -nostdlib -Wall -Wextra \
          -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(STB_DIR) -I$(XXH_DIR)

OBJS := obj/wave_refraction.o obj/cliff_drift.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/wave_refraction.o: src/wave_refraction.c src/coastal.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/cliff_drift.o: src/cliff_drift.c src/coastal.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/coastal.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -Wno-unused-parameter -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --export-memory \
		--gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
