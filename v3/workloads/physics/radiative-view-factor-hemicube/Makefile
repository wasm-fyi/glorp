CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MESHOPT_DIR := ../../../../vendor/meshoptimizer/src
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
                -I$(MESHOPT_DIR) -I$(XXH_DIR) \
                -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' -DGLORP_HEAP_BYTES=8388608u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror -Wno-unused-but-set-variable
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter
LDFLAGS  := --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/meshopt_alloc.o obj/meshopt_spatial.o obj/meshopt_vcache.o \
        obj/scene.o obj/hemicube.o obj/radiosity.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/meshopt_alloc.o: $(MESHOPT_DIR)/allocator.cpp | obj
	$(CXX) $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wno-unused-parameter -c $< -o $@

obj/meshopt_spatial.o: $(MESHOPT_DIR)/spatialorder.cpp | obj
	$(CXX) $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wno-unused-parameter -c $< -o $@

obj/meshopt_vcache.o: $(MESHOPT_DIR)/vcacheoptimizer.cpp | obj
	$(CXX) $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wno-unused-parameter -c $< -o $@

obj/scene.o: src/scene.cpp src/radiosity.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/hemicube.o: src/hemicube.cpp src/radiosity.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/radiosity.o: src/radiosity.cpp src/radiosity.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/radiosity.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/hemicube_v3.wasm: src/hemicube_v3.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/hemicube_v3.wasm Makefile
	$(WASM_MERGE) --enable-multimemory --enable-exception-handling --enable-simd \
		--enable-relaxed-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-extended-const \
		--enable-reference-types --enable-multivalue --enable-mutable-globals \
		obj/cpp_part.wasm env obj/hemicube_v3.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
