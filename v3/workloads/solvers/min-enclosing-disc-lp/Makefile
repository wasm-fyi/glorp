CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
	-mtail-call -msimd128 -mrelaxed-simd -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-rtti -Wall -Wextra -Werror -Wno-unused-parameter
CFLAGS   := $(COMMON) -std=c11 -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/welzl2d.o obj/welzl3d.o obj/main.o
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

obj/welzl2d.o: src/welzl2d.cpp src/welzl.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/welzl3d.o: src/welzl3d.cpp src/welzl.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/welzl.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=131072 $(OBJS) -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
