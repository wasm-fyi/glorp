CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
	-mtail-call -msimd128 -mrelaxed-simd -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-rtti -Wall -Wextra -Werror -Wno-unused-parameter
CFLAGS   := $(COMMON) -std=c11 -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/instances.o obj/carlier.o obj/bottleneck.o obj/tabu.o obj/main.o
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

obj/instances.o: src/instances.cpp src/jssp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/carlier.o: src/carlier.cpp src/jssp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/bottleneck.o: src/bottleneck.cpp src/jssp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/tabu.o: src/tabu.cpp src/jssp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/jssp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS) Makefile
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/jssp_mem.wasm: src/jssp_mem.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/jssp_mem.wasm Makefile
	$(WASM_MERGE) --enable-simd --enable-relaxed-simd --enable-tail-call \
		--enable-extended-const --enable-exception-handling --enable-reference-types \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals --enable-multimemory \
		obj/cpp_part.wasm env obj/jssp_mem.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
