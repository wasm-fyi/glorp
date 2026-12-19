CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
VENDOR_MESHOPT := ../../../../vendor/meshoptimizer/src
VENDOR_XXHASH := ../../../../vendor/xxHash
SHIM_DIR := ../../../../shared/wasm_shim

COMMON_FLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory -mextended-const \
	-msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_XXH3 \
	-Isrc -I$(VENDOR_MESHOPT) -I$(VENDOR_XXHASH) -I$(SHIM_DIR) -I$(SHIM_DIR)/include
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11 -fno-builtin

OBJS := \
	obj/scene.o \
	obj/bvh2_builder.o \
	obj/cwbvh8.o \
	obj/tracer_relaxed.o \
	obj/main.o \
	obj/meshopt_allocator.o \
	obj/meshopt_indexgen.o \
	obj/meshopt_spatial.o \
	obj/meshopt_vcache.o \
	obj/meshopt_clusterizer.o \
	obj/xxhash.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/scene.o: src/scene.cpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bvh2_builder.o: src/bvh2_builder.cpp src/bvh2_builder.hpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cwbvh8.o: src/cwbvh8.cpp src/cwbvh8.hpp src/bvh2_builder.hpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/tracer_relaxed.o: src/tracer_relaxed.cpp src/tracer_relaxed.hpp src/cwbvh8.hpp src/bvh2_builder.hpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/tracer_relaxed.hpp src/cwbvh8.hpp src/bvh2_builder.hpp src/scene.hpp src/math3d.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_allocator.o: $(VENDOR_MESHOPT)/allocator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_indexgen.o: $(VENDOR_MESHOPT)/indexgenerator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_spatial.o: $(VENDOR_MESHOPT)/spatialorder.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_vcache.o: $(VENDOR_MESHOPT)/vcacheoptimizer.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_clusterizer.o: $(VENDOR_MESHOPT)/clusterizer.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_XXHASH)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
