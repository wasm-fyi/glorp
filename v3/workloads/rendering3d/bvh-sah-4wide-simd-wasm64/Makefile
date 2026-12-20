CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
VENDOR_MESHOPT := ../../../../vendor/meshoptimizer/src
SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm64 -O2 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib -DGLORP_HEAP_BYTES=4194304 \
	-Isrc -I$(VENDOR_MESHOPT) -I$(SHIM_DIR) -I$(SHIM_DIR)/include
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -fno-builtin

OBJS := \
	obj/scene.o \
	obj/qbvh.o \
	obj/tracer.o \
	obj/main.o \
	obj/meshopt_allocator.o \
	obj/meshopt_indexgen.o \
	obj/meshopt_spatial.o \
	obj/meshopt_vcache.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/scene.o: src/scene.cpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/qbvh.o: src/qbvh.cpp src/qbvh.hpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/tracer.o: src/tracer.cpp src/tracer.hpp src/qbvh.hpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/tracer.hpp src/qbvh.hpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_allocator.o: $(VENDOR_MESHOPT)/allocator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_indexgen.o: $(VENDOR_MESHOPT)/indexgenerator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_spatial.o: $(VENDOR_MESHOPT)/spatialorder.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_vcache.o: $(VENDOR_MESHOPT)/vcacheoptimizer.cpp | obj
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
