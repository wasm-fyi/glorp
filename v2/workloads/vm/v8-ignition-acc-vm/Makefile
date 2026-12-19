NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm32 -O3 -fno-lto -msimd128 -mmultivalue -Xclang -target-abi -Xclang experimental-mv \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmutable-globals \
	-nostdlib -Isrc -I"$(NIM_LIB)" -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.nim src/values.nim src/shapes.nim src/ic.nim src/bytecode.nim src/vm.nim src/workloads.nim src/simd_ic.nim src/simd_ic.c src/simd_ic.h src/panicoverride.nim
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off --checks:off --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed src/main.nim
	for f in .nimcache/*.c src/simd_ic.c ../../../../shared/wasm_shim/glorp_shim.c; do \
		base=$$(basename $$f .c); \
		$(CC) $(CFLAGS) -c $$f -o obj/$$base.o; \
	done
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all obj/*.o -o $(TARGET)
	rm -rf .nimcache obj

clean:
	rm -rf .nimcache obj $(TARGET) *.o
