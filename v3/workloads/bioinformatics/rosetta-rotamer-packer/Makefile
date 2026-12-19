CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -msimd128 -mrelaxed-simd \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/rotamer_lib.o obj/energy_fn.o obj/dee_anneal.o obj/main.o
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

obj/rotamer_lib.o: src/rotamer_lib.cpp src/packer_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/energy_fn.o: src/energy_fn.cpp src/packer_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/dee_anneal.o: src/dee_anneal.cpp src/packer_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/packer_types.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(CXX) --target=wasm32 -flto -nostdlib \
		-Wl,--no-entry -Wl,--allow-undefined \
		-Wl,--export=benchmark -Wl,--export=memory -Wl,--gc-sections -Wl,--strip-all \
		$(OBJS) -o $@

obj/packer_hints.wasm: src/packer_hints.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/packer_hints.wasm Makefile
	$(WASM_MERGE) --all-features \
		obj/cpp_part.wasm env obj/packer_hints.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
