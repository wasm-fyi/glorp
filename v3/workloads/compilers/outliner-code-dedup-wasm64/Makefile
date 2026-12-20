CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm64 -O3 -flto -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-msimd128 -mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	$(INCLUDES) $(DEFINES)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -std=c11

LDFLAGS := --target=wasm64 -O3 -flto -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-msimd128 -mmultivalue -mreference-types -mmutable-globals -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/suffix_tree.o \
	obj/outliner.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/suffix_tree.o: src/suffix_tree.cpp src/suffix_tree.hpp src/ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/outliner.o: src/outliner.cpp src/outliner.hpp src/suffix_tree.hpp src/ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/outliner.hpp src/suffix_tree.hpp src/ir.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --enable-memory64 --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-simd --enable-reference-types --enable-multivalue --enable-mutable-globals \
		-O3 --converge $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
