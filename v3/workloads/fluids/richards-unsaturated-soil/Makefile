CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
STB_DIR := ../../../../vendor/stb
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -fno-builtin -nostdlib -Wall -Wextra \
                -DGLORP_HEAP_BYTES=8388608u \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(STB_DIR) -I$(XXHASH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS   := $(COMMON_FLAGS) -std=c11

OBJS := obj/van_genuchten.o obj/picard_newton.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/van_genuchten.o: src/van_genuchten.cpp src/soil_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/picard_newton.o: src/picard_newton.cpp src/soil_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/soil_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -c $< -o $@

obj/core.wasm: $(OBJS)
	$(CXX) --target=wasm32 -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark \
		-Wl,--allow-undefined -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/richards_v3.wasm: src/richards_v3.wat | obj
	wasm-tools parse $< -o $@

$(TARGET): obj/core.wasm obj/richards_v3.wasm Makefile
	wasm-merge obj/core.wasm main obj/richards_v3.wasm env --all-features -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
