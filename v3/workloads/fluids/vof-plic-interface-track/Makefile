CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_XXH3 -DXXH_NO_STDLIB \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11

OBJS := obj/plic_reconstruct.o obj/advect_split.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/plic_reconstruct.o: src/plic_reconstruct.cpp src/vof_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/advect_split.o: src/advect_split.cpp src/vof_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/vof_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(CXX) --target=wasm64 -nostdlib \
		-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $(TARGET)
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
