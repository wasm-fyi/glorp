CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
AES_DIR  := ../../../../vendor/tiny-AES-c

COMMON_FLAGS := --target=wasm32 -Os -mbulk-memory -msign-ext -mnontrapping-fptoint \
                -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=262144u \
                -DAES128=1 -DCBC=0 -DECB=1 -DCTR=1 \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(AES_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -Wall -Wextra

OBJS := obj/glorp_shim.o obj/aes.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/aes.o: $(AES_DIR)/aes.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/eax.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/eax_branch_mm.wasm: src/eax_branch_mm.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/eax_branch_mm.wasm Makefile
	$(WASM_MERGE) --all-features obj/core.wasm env obj/eax_branch_mm.wasm env -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
