CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SNAPPY_DIR := ../../../../vendor/snappy
SHIM_DIR   := ../../../../shared/wasm_shim

INCLUDES := -Isrc/compat -I$(SNAPPY_DIR) -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES  := -DHAVE_CONFIG_H=1 -DGLORP_HEAP_BYTES=4194304u

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Oz -mcpu=mvp -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS       := $(COMMON_FLAGS)
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/main.cpp src/framing.cpp src/framing.hpp $(SHIM_DIR)/glorp_shim.c
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CXX) $(CXXFLAGS) -c $(SNAPPY_DIR)/snappy.cc -o snappy.o
	$(CXX) $(CXXFLAGS) -c $(SNAPPY_DIR)/snappy-sinksource.cc -o snappy-sinksource.o
	$(CXX) $(CXXFLAGS) -c $(SNAPPY_DIR)/snappy-stubs-internal.cc -o snappy-stubs-internal.o
	$(CXX) $(CXXFLAGS) -c $(SNAPPY_DIR)/snappy-c.cc -o snappy-c.o
	$(CXX) $(CXXFLAGS) -c src/framing.cpp -o framing.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) $(LDFLAGS) \
		glorp_shim.o snappy.o snappy-sinksource.o snappy-stubs-internal.o snappy-c.o framing.o main.o \
		-o $(TARGET)
	wasm-opt --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -Oz $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
