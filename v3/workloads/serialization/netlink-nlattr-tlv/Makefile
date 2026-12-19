CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mreference-types -mmultivalue -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=524288u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

VENDOR_CFLAGS := $(COMMON_FLAGS) -Wno-unused-parameter
SRC_CFLAGS := $(COMMON_FLAGS) -Wall -Wextra -Werror

OBJS := \
	obj/glorp_shim.o \
	obj/xxhash.o \
	obj/rtnetlink_codec.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/rtnetlink_codec.o: src/rtnetlink_codec.c src/netlink_wire.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/netlink_wire.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/nlattr_rings.wasm: src/nlattr_rings.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/nlattr_rings.wasm Makefile
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/nlattr_rings.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
