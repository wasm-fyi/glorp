CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR       := ../../../../shared/wasm_shim
VENDOR_MESHOPT := ../../../../vendor/meshoptimizer/src
VENDOR_XXHASH  := ../../../../vendor/xxHash
VENDOR_STB     := ../../../../vendor/stb

COMMON_FLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -mmutable-globals -nostdlib \
                -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_MESHOPT) -I$(VENDOR_XXHASH) -I$(VENDOR_STB)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS   := $(COMMON_FLAGS) -std=c11 -fno-builtin

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/meshopt_allocator.o \
	obj/meshopt_indexgen.o \
	obj/meshopt_vcache.o \
	obj/meshopt_clusterizer.o \
	obj/scene_meshlet.o \
	obj/vis_raster.o \
	obj/bary_shade_relaxed.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(VENDOR_XXHASH)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/meshopt_allocator.o: $(VENDOR_MESHOPT)/allocator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_indexgen.o: $(VENDOR_MESHOPT)/indexgenerator.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_vcache.o: $(VENDOR_MESHOPT)/vcacheoptimizer.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/meshopt_clusterizer.o: $(VENDOR_MESHOPT)/clusterizer.cpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/scene_meshlet.o: src/scene_meshlet.cpp src/visbuf.hpp | obj
	$(CXX) $(CXXFLAGS) -Wall -Wextra -Werror -Wno-unused-function -c $< -o $@

obj/vis_raster.o: src/vis_raster.cpp src/visbuf.hpp | obj
	$(CXX) $(CXXFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/bary_shade_relaxed.o: src/bary_shade_relaxed.cpp src/visbuf.hpp | obj
	$(CXX) $(CXXFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.cpp src/visbuf.hpp | obj
	$(CXX) $(CXXFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
