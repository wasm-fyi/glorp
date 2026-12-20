CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

XXHASH_DIR := ../../../../vendor/xxHash
STB_DIR    := ../../../../vendor/stb
SHIM_DIR   := ../../../../shared/wasm_shim

INCLUDES := -Isrc -I$(XXHASH_DIR) -I$(STB_DIR) -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES  := -DGLORP_HEAP_BYTES=2097152u

COMMON_FLAGS := --target=wasm64 -O2 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -DXXH_STATIC_LINKING_ONLY -std=c++20 -fno-exceptions -fno-rtti
CFLAGS       := $(COMMON_FLAGS)
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/main.cpp src/contour.cpp src/contour.hpp src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c $(XXHASH_DIR)/xxhash.c
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CC) $(CFLAGS) -c $(XXHASH_DIR)/xxhash.c -o xxhash.o
	$(CXX) $(CXXFLAGS) -c src/contour.cpp -o contour.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) -mwasm64 $(LDFLAGS) \
		glorp_shim.o glorp_math_fmt.o xxhash.o contour.o main.o \
		-o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O2 $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
