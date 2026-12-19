NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

SRCS := src/panicoverride.nim src/dct8x8.nim src/rdoq_viterbi.nim src/main.nim src/rdoq_rsimd.c src/rdoq_exn_ref.wat
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile $(SRCS)
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:none --threads:off --tlsEmulation:off \
		--noMain --compileOnly --nimcache:.nimcache -d:release -d:danger --opt:speed src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o" || exit 1; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/rdoq_rsimd.c -o obj/rdoq_rsimd.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark \
		--export=rdoq_kernel_intra_c --export=rdoq_kernel_inter_c \
		--export=rdoq_kernel_chroma_c --export=rdoq_checked_trellis_c \
		--export-memory --gc-sections --strip-all obj/*.o -o obj/nim_part.wasm
	$(WASM_TOOLS) parse src/rdoq_exn_ref.wat -o obj/rdoq_exn_ref.wasm
	$(WASM_MERGE) --enable-simd --enable-relaxed-simd --enable-exception-handling \
		--enable-reference-types --enable-gc \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals \
		obj/nim_part.wasm env obj/rdoq_exn_ref.wasm env -o $(TARGET)
	rm -rf .nimcache obj

clean:
	rm -rf .nimcache obj $(TARGET)
