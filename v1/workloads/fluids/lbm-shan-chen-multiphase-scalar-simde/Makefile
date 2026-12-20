CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
COMMON_FLAGS := --target=wasm32 -mcpu=mvp -mno-simd128 -mno-relaxed-simd -I../../../../vendor/SIMDe -O3 -flto \
	-mmultivalue -nostdlib -DGLORP_HEAP_BYTES=2097152 \
	-Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -fno-builtin
LDFLAGS := --target=wasm32 -mcpu=mvp -mno-simd128 -mno-relaxed-simd -I../../../../vendor/SIMDe -O3 -flto -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := obj/shan_chen.o obj/main.o obj/glorp_shim.o obj/glorp_math_fmt.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/shan_chen.o: src/shan_chen.cpp src/shan_chen.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/shan_chen.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET) *.o
