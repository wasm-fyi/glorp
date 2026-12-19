NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mtail-call -mextended-const -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

SRCS := src/panicoverride.nim src/jtlb.nim src/cpu64.nim src/guest_os.nim src/main.nim src/r4000_simd.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off \
		--noMain --compileOnly --nimcache:.nimcache -d:release -d:danger --opt:speed src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -c src/r4000_simd.c -o obj/r4000_simd.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -std=c11 -c $(XXHASH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all obj/*.o -o $(TARGET)
	rm -rf .nimcache obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf .nimcache obj $(TARGET)
