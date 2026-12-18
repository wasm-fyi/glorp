CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES  := -DGLORP_HEAP_BYTES=65536u

COMMON_FLAGS := --target=wasm32 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS       := $(COMMON_FLAGS)
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/main.cpp src/sid6581.cpp src/sid6581.hpp $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CXX) $(CXXFLAGS) -c src/sid6581.cpp -o sid6581.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) $(LDFLAGS) glorp_shim.o sid6581.o main.o -o $(TARGET)
	wasm-opt --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Oz $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
