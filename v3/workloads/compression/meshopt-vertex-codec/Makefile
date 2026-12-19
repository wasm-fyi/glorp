CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MESHOPT_DIR := ../../../../vendor/meshoptimizer/src
XXH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MESHOPT_DIR) -I$(XXH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0'

COMMON := --target=wasm64 -O3 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CFLAGS := $(COMMON) -std=c11 -Wall -Wextra -Werror
MESHOPT_CXXFLAGS := $(COMMON) -std=c++17 -fno-exceptions -fno-rtti -w

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/cpp_alloc.o \
	obj/meshopt_allocator.o \
	obj/meshopt_vertexcodec.o \
	obj/meshopt_indexcodec.o \
	obj/meshopt_vcache.o \
	obj/meshopt_vfetch.o \
	obj/mesh_gen.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(COMMON) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(COMMON) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(COMMON) -c $< -o $@

obj/cpp_alloc.o: src/cpp_alloc.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_allocator.o: $(MESHOPT_DIR)/allocator.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_vertexcodec.o: $(MESHOPT_DIR)/vertexcodec.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_indexcodec.o: $(MESHOPT_DIR)/indexcodec.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_vcache.o: $(MESHOPT_DIR)/vcacheoptimizer.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/meshopt_vfetch.o: $(MESHOPT_DIR)/vfetchoptimizer.cpp | obj
	$(CXX) $(MESHOPT_CXXFLAGS) -c $< -o $@

obj/mesh_gen.o: src/mesh_gen.c src/mesh_codec.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/mesh_codec.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/c_part.wasm: $(OBJS)
	$(LD) -mwasm64 --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all $(OBJS) -o $@

obj/exn_codec.wasm: src/exn_codec.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/exn_codec.wasm Makefile
	$(WASM_MERGE) --enable-memory64 --enable-exception-handling --enable-bulk-memory \
		--enable-sign-ext --enable-nontrapping-float-to-int --enable-reference-types \
		--enable-multivalue --enable-mutable-globals \
		obj/c_part.wasm env obj/exn_codec.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
