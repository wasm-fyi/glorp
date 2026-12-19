NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const \
          -fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/panicoverride.nim src/obu.nim src/cdf_codec.nim src/main.nim src/cdf_simd.c
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off \
		--noMain --compileOnly --nimcache:.nimcache -d:release -d:danger --opt:speed src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/cdf_simd.c -o obj/cdf_simd.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --lto-O3 --no-entry --export=benchmark --gc-sections --strip-all obj/*.o -o $(TARGET)
	rm -rf .nimcache obj

clean:
	rm -rf .nimcache obj $(TARGET)
