CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -mtail-call -msimd128 -mrelaxed-simd -mextended-const \
          -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
          -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON) -std=c11 -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/solomon_suite.o obj/neighborhoods.o obj/tabu_solver.o obj/main.o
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

obj/solomon_suite.o: src/solomon_suite.cpp src/vrptw.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/neighborhoods.o: src/neighborhoods.cpp src/vrptw.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/tabu_solver.o: src/tabu_solver.cpp src/vrptw.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/vrptw.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/vrp_eh.wasm: src/vrp_eh.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/vrp_eh.wasm Makefile
	$(WASM_MERGE) --enable-simd --enable-relaxed-simd --enable-tail-call \
		--enable-extended-const --enable-exception-handling --enable-reference-types \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals \
		obj/cpp_part.wasm env obj/vrp_eh.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
