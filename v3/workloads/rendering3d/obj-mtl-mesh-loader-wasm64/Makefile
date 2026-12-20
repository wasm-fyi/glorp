CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR    := ../../../../shared/wasm_shim
XXHASH_DIR  := ../../../../vendor/xxHash
MESHOPT_DIR := ../../../../vendor/meshoptimizer/src

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) -I$(MESHOPT_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u

COMMON_FLAGS := --target=wasm64 -Os -mcpu=mvp \
	-mno-sign-ext -mno-bulk-memory -mno-mutable-globals -mno-nontrapping-fptoint -mno-reference-types -mno-multivalue \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
MESHOPT_CXXFLAGS := $(COMMON_FLAGS) -std=c++17 -fno-exceptions -fno-rtti -w
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm
OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/meshopt_allocator.o \
	obj/meshopt_indexgenerator.o \
	obj/meshopt_vcache.o \
	obj/meshopt_vfetch.o \
	obj/obj_mtl.o \
	obj/tbn.o \
	obj/main.o

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/meshopt_allocator.o: $(MESHOPT_DIR)/allocator.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_indexgenerator.o: $(MESHOPT_DIR)/indexgenerator.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_vcache.o: $(MESHOPT_DIR)/vcacheoptimizer.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_vfetch.o: $(MESHOPT_DIR)/vfetchoptimizer.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/obj_mtl.o: src/obj_mtl.cpp src/obj_mtl.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/tbn.o: src/tbn.cpp src/obj_mtl.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/obj_mtl.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
