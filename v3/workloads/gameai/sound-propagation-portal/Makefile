CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
	-mtail-call -msimd128 -mrelaxed-simd -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
	obj/portal_graph.o obj/main.o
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

obj/portal_graph.o: src/portal_graph.cpp src/acoustic.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/acoustic.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $@
	wasm-tools validate --features=wasm3 $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
