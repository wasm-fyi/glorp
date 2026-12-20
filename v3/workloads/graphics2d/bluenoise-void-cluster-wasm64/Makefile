CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR := ../../../../shared/wasm_shim

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES  := -DNDEBUG -DGLORP_HEAP_BYTES=2097152u

COMMON_FLAGS := --target=wasm64 -O2 -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := --target=wasm64 -O2 -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/void_cluster.o \
	obj/spectral_dither.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/void_cluster.o: src/void_cluster.cpp src/void_cluster.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/spectral_dither.o: src/spectral_dither.cpp src/spectral_dither.hpp src/void_cluster.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/void_cluster.hpp src/spectral_dither.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --enable-memory64 --enable-simd --enable-nontrapping-float-to-int --enable-bulk-memory \
		--enable-sign-ext --enable-reference-types --enable-multivalue --enable-mutable-globals \
		-O2 $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
