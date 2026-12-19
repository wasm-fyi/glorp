NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
NIM_LIB := $(shell $(NIM) dump 2>&1 | grep '/lib$$' | head -n1)

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

INCLUDES := -I"$(NIM_LIB)" -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES  := -DNDEBUG -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)

SRCS := src/panicoverride.nim src/beta_binom.nim src/cbs_dmr.nim src/main.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/exn_cbs.wasm: src/exn_cbs.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): Makefile $(SRCS) obj/exn_cbs.wasm | obj
	rm -rf .nimcache
	$(NIM) c --cpu:wasm32 --os:standalone --mm:arc --threads:off --tlsEmulation:off \
		-d:useMalloc --noMain --compileOnly --nimcache:.nimcache -d:release --opt:size src/main.nim
	for f in .nimcache/*.c; do \
		$(CC) $(CFLAGS) -w -c "$$f" -o "obj/$$(basename "$$f" .c).o"; \
	done
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -std=c11 -Wno-unused-parameter -c $(XXH_DIR)/xxhash.c -o obj/xxhash.o
	$(LD) --no-entry --allow-undefined --export=benchmark --export=nim_cbs_scan_raw --export=nim_write_ab \
		--export-memory --gc-sections --strip-all -z stack-size=131072 obj/*.o -o obj/nim_part.wasm
	$(WASM_MERGE) obj/nim_part.wasm env obj/exn_cbs.wasm env \
		--enable-exception-handling --enable-multivalue --enable-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-mutable-globals --enable-reference-types -o $(TARGET)
	rm -rf .nimcache obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf .nimcache obj $(TARGET)
