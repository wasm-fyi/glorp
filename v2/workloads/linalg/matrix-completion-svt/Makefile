NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304 -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
SRCS := src/panicoverride.nim src/sparse_obs.nim src/svd_core.nim src/svt_solver.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/svt_simd.c Makefile
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --threads:off --tlsEmulation:off -d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	$(CC) $(CFLAGS) -c .nimcache/*.c src/svt_simd.c ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(LD) --no-entry --export=benchmark -z stack-size=262144 --lto-O3 --gc-sections --strip-all *.o -o $(TARGET)
	rm -rf .nimcache
	find . -maxdepth 1 -name '*.o' -delete

clean:
	rm -rf .nimcache $(TARGET)
	find . -maxdepth 1 -name '*.o' -delete
