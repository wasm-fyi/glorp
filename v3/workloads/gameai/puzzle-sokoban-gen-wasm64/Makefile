CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_OPT := wasm-opt

SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm64 -O3 -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=2097152 -I$(SHIM_DIR) -I$(SHIM_DIR)/include -Wall -Wextra -Werror
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/sokoban.hpp src/generator.cpp src/solver.cpp src/main.cpp src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c
	$(CC) $(CFLAGS) -Wno-unused-parameter -c src/glorp64_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CXX) $(CXXFLAGS) -c src/generator.cpp -o generator.o
	$(CXX) $(CXXFLAGS) -c src/solver.cpp -o solver.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) -mwasm64 $(LDFLAGS) glorp_shim.o glorp_math_fmt.o generator.o solver.o main.o -o $(TARGET)
	$(WASM_OPT) --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
