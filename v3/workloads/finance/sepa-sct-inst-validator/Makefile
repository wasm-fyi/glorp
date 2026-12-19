CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)
DEFINES  := -DNDEBUG -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 -msign-ext -mbulk-memory -mnontrapping-fptoint \
	-fno-builtin -nostdlib -std=c11 $(INCLUDES) $(DEFINES)

C_OBJS := obj/glorp_shim.o obj/xxhash.o obj/validator.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/validator.o: src/validator.c src/sct_inst.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/sct_inst.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark \
		--export=c_validate_sct_inst --export-memory --gc-sections --strip-all \
		$(C_OBJS) -o $@

obj/sct_v3_exn.wasm: src/sct_v3_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/sct_v3_exn.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/sct_v3_exn.wasm env -o $@
	rm -rf obj
	wasm-tools validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
