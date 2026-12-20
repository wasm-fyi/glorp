NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := \
	src/panicoverride.nim \
	src/types.nim \
	src/scene_gen.nim \
	src/pyramid.nim \
	src/ssim_core.nim \
	src/main.nim

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/simd_kernels.c Makefile
	$(NIM) c --cpu:wasm64 --os:standalone --mm:none --threads:off --noMain --compileOnly \
		--nimcache:.nimcache -d:release -d:danger --opt:speed src/main.nim
	mkdir -p .nimcache/obj
	for f in .nimcache/*.c; do $(CC) $(CFLAGS) -Wno-unused-variable -Wno-unused-function -c "$$f" -o ".nimcache/obj/$$(basename "$$f" .c).o"; done
	$(CC) $(CFLAGS) -Wall -Wextra -Wno-unused-parameter -c src/simd_kernels.c -o .nimcache/obj/simd_kernels.o
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o .nimcache/obj/glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o .nimcache/obj/glorp_math_fmt.o
	$(LD) -mwasm64 $(LDFLAGS) .nimcache/obj/*.o -o $(TARGET)
	rm -rf .nimcache

clean:
	rm -rf .nimcache $(TARGET)
