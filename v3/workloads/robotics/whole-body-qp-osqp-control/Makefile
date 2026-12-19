CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmutable-globals -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter

OBJS := obj/dynamics.o obj/osqp_admm.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/dynamics.o: src/dynamics.cpp src/wbc.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/osqp_admm.o: src/osqp_admm.cpp src/wbc.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/wbc.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS) Makefile
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory \
		--lto-O3 --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/wbc_hints.wasm: src/wbc_hints.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/wbc_hints.wasm Makefile
	$(WASM_MERGE) --all-features obj/cpp_part.wasm main obj/wbc_hints.wasm wbc_hints -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
