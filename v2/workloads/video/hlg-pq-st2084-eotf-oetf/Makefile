CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -O3 -flto \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u \
	-DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0' \
	-Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
	-I../../../../vendor/xxHash \
	-Wall -Wextra -Wno-unused-parameter \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

SRCS := src/hdr_simd.c src/main.c \
	../../../../shared/wasm_shim/glorp_shim.c \
	../../../../shared/wasm_shim/glorp_math_fmt.c
HDRS := src/hdr_transfer.h

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CC) $(CFLAGS) -o $@ $(SRCS)

clean:
	rm -f out.wasm *.o
