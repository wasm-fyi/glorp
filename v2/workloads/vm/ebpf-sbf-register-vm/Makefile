CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
CFLAGS := --target=wasm32 -O3 -mnontrapping-fptoint -mmultivalue -Xclang -target-abi -Xclang experimental-mv \
	-mbulk-memory -msign-ext -mreference-types -mmutable-globals -nostdlib \
	-DGLORP_HEAP_BYTES=1048576 \
	-DBLAKE3_NO_SSE2 -DBLAKE3_NO_SSE41 -DBLAKE3_NO_AVX2 -DBLAKE3_NO_AVX512 -DBLAKE3_NO_NEON \
	-Isrc \
	-I../../../../shared/wasm_shim \
	-I../../../../shared/wasm_shim/include \
	-I../../../../vendor/BLAKE3/c \
	-I../../../../vendor/xxHash

SRCS := src/memory.c src/verifier.c src/syscalls.c src/vm.c src/programs.c src/main.c \
	../../../../shared/wasm_shim/glorp_shim.c \
	../../../../shared/wasm_shim/glorp_math_fmt.c \
	../../../../vendor/BLAKE3/c/blake3.c \
	../../../../vendor/BLAKE3/c/blake3_dispatch.c \
	../../../../vendor/BLAKE3/c/blake3_portable.c \
	../../../../vendor/xxHash/xxhash.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	mkdir -p obj
	for f in $(SRCS); do \
		base=$$(basename $$f .c); \
		$(CC) $(CFLAGS) -c $$f -o obj/$$base.o; \
	done
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all obj/*.o -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET) *.o
