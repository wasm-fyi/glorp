CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL

COMMON_FLAGS := --target=wasm32 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/ac3.o obj/ac4.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ac3.o: src/ac3.cpp src/csp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/ac4.o: src/ac4.cpp src/csp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/csp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features -Os $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
