CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mextended-const -mbulk-memory \
	-msign-ext -mnontrapping-fptoint -fno-builtin -nostdlib -Wall -Wextra -Werror \
	-DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/xxhash.o obj/sql_compiler.o obj/vector_vm.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/sql_compiler.o: src/sql_compiler.cpp src/sql_ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/vector_vm.o: src/vector_vm.cpp src/sql_ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/sql_ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
