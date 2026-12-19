CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const -mmutable-globals \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_XXH3 -DXXH_NO_STDLIB \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)/xxHash -I$(VENDOR_DIR)/stb

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter

OBJS := obj/bc7_tables.o obj/bc7_simd.o obj/bc7_codec.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/bc7_tables.o: src/bc7_tables.cpp src/bc7_tables.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bc7_simd.o: src/bc7_simd.cpp src/bc7_simd.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bc7_codec.o: src/bc7_codec.cpp src/bc7_codec.hpp src/bc7_tables.hpp src/bc7_simd.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/bc7_tables.hpp src/bc7_simd.hpp src/bc7_codec.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_DIR)/xxHash/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
