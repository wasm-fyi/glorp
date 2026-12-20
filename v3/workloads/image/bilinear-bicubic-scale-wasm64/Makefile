CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash
STB_DIR    := ../../../../vendor/stb

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) -I$(STB_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_STATIC_LINKING_ONLY

COMMON_FLAGS := --target=wasm64 -Oz -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm
OBJS := glorp_shim.o glorp_math_fmt.o xxhash.o main.o

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: src/glorp64_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $< -o $@

xxhash.o: $(XXHASH_DIR)/xxhash.c
	$(CC) $(CFLAGS) -c $< -o $@

main.o: src/main.cpp src/resampler.hpp
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Oz $(TARGET) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f $(OBJS) $(TARGET)
