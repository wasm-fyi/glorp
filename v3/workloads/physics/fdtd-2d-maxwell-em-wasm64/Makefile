CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR    := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR)
DEFINES  := -DNDEBUG -DGLORP_HEAP_BYTES=4194304u

COMMON_FLAGS := --target=wasm64 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := --target=wasm64 -O3 -flto -msimd128 -mbulk-memory -msign-ext \
	-mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections \
	-Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/kiss_fft.o \
	obj/kiss_fftr.o \
	obj/pml.o \
	obj/yee_grid.o \
	obj/structures.o \
	obj/spectrum.o \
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

obj/kiss_fft.o: $(KISSFFT_DIR)/kiss_fft.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kiss_fftr.o: $(KISSFFT_DIR)/kiss_fftr.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/pml.o: src/pml.cpp src/pml.hpp src/yee_grid.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/yee_grid.o: src/yee_grid.cpp src/yee_grid.hpp src/pml.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/structures.o: src/structures.cpp src/structures.hpp src/yee_grid.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/spectrum.o: src/spectrum.cpp src/spectrum.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/yee_grid.hpp src/pml.hpp src/structures.hpp src/spectrum.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --enable-memory64 --enable-simd --enable-nontrapping-float-to-int --enable-bulk-memory \
		--enable-sign-ext --enable-reference-types --enable-multivalue --enable-mutable-globals \
		-O3 --converge $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
