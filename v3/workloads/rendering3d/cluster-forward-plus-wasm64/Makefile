CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib -DGLORP_HEAP_BYTES=4194304 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -fno-builtin

OBJS := \
	obj/cluster_grid.o \
	obj/shading.o \
	obj/main.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/cluster_grid.o: src/cluster_grid.cpp src/cluster_grid.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/shading.o: src/shading.cpp src/shading.hpp src/cluster_grid.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/shading.hpp src/cluster_grid.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
