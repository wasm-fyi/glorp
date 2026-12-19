CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib -DGLORP_HEAP_BYTES=131072 \
	-Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -fno-builtin

OBJS := obj/block_solver.o obj/scene.o obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

obj:
	mkdir -p obj

obj/block_solver.o: src/block_solver.cpp src/block_solver.hpp src/math_simd.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/scene.o: src/scene.cpp src/block_solver.hpp src/math_simd.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/block_solver.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

clean:
	rm -rf obj $(TARGET)
