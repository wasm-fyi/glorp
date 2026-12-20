CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
VENDOR_QOI := ../../../../vendor/qoi

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_QOI)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u

COMMON_FLAGS := --target=wasm64 -Oz -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	$(INCLUDES) $(DEFINES)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/simd_pixel.o obj/qoi_verify.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/simd_pixel.o: src/simd_pixel.cpp src/simd_pixel.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/qoi_verify.o: src/qoi_verify.cpp src/simd_pixel.hpp $(VENDOR_QOI)/qoi.h | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/simd_pixel.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
