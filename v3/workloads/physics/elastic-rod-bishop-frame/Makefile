CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm64 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
                -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=XXH_SCALAR '-DXXH_HAS_INCLUDE(x)=0' -DGLORP_HEAP_BYTES=8388608ULL

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter
LDFLAGS  := -mwasm64 --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/rt_builtins.o \
        obj/bishop_frame.o obj/rod_energy.o obj/banded_solver.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/rt_builtins.o: src/rt_builtins.c | obj
	$(CC) $(CFLAGS) -x c -c $< -o $@

obj/bishop_frame.o: src/bishop_frame.cpp src/rod.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/rod_energy.o: src/rod_energy.cpp src/rod.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/banded_solver.o: src/banded_solver.cpp src/rod.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/rod.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/rod_mem64.wasm: src/rod_mem64.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/rod_mem64.wasm Makefile
	$(WASM_MERGE) --all-features obj/cpp_part.wasm env obj/rod_mem64.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
