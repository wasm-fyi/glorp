CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash
QOI_DIR := ../../../../vendor/qoi

COMMON_FLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
	-msign-ext -mnontrapping-fptoint -mextended-const -mtail-call \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_XXH3 -DXXH_VECTOR=0 \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) -I$(QOI_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11 -fno-builtin

OBJS := \
	obj/scene.o \
	obj/pssmlt.o \
	obj/main.o \
	obj/xxhash.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/scene.o: src/scene.cpp src/scene.hpp src/vec3.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/pssmlt.o: src/pssmlt.cpp src/pssmlt.hpp src/scene.hpp src/vec3.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/pssmlt.hpp src/scene.hpp src/vec3.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
