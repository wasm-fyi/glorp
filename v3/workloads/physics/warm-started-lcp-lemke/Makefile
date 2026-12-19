NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STDLIB -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mtail-call -mextended-const -mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/main.nim src/contact_network.nim src/lemke_solver.nim src/panicoverride.nim src/lemke_simd.c src/lcp_bank.wat
	rm -rf .nimcache obj
	mkdir -p obj
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --threads:off --tlsEmulation:off \
		-d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:speed --checks:off src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o" || exit 1; \
	done
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/lemke_simd.c -o obj/lemke_simd.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all obj/*.o -o obj/core.wasm
	$(WASM_TOOLS) parse src/lcp_bank.wat -o obj/lcp_bank.wasm
	$(WASM_MERGE) obj/core.wasm env obj/lcp_bank.wasm env \
		--enable-multimemory --enable-simd --enable-relaxed-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-tail-call --enable-extended-const --enable-reference-types \
		--enable-multivalue --enable-mutable-globals -o $(TARGET)
	rm -rf .nimcache obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf .nimcache obj $(TARGET)
