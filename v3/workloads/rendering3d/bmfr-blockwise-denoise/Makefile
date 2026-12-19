CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
QOI_DIR := ../../../../vendor/qoi

CFLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
	-mextended-const -mtail-call -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 -DNDEBUG \
	-DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-DQOI_NO_STDIO \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(QOI_DIR)

C_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
	obj/scene_gbuf.o obj/bmfr_qr.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/scene_gbuf.o: src/scene_gbuf.c src/bmfr.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/bmfr_qr.o: src/bmfr_qr.c src/bmfr.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/bmfr.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark \
		--export-memory --gc-sections --strip-all $(C_OBJS) -o $@

obj/bmfr_ops.wasm: src/bmfr_ops.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/bmfr_ops.wasm
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/bmfr_ops.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
