CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
COMMON_FLAGS := --target=wasm32 -Oz -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib -DGLORP_HEAP_BYTES=65536 \
	-Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -fno-builtin

OBJS := obj/blake2bp.o obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/blake2bp.o: src/blake2bp.cpp src/blake2bp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/blake2bp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
