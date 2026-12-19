CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge
SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd \
                -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
                -mmultivalue -mreference-types -mbulk-memory -msign-ext \
                -mnontrapping-fptoint -mextended-const -fno-builtin -nostdlib \
                -Wall -Wextra -Werror \
                -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-rtti
CFLAGS := $(COMMON_FLAGS) -std=c11

OBJS := obj/qp_solver.o obj/flatness.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/qp_solver.o: src/qp_solver.cpp src/min_snap.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/flatness.o: src/flatness.cpp src/min_snap.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/min_snap.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -DXXH_NO_XXH3 -Wno-unused-parameter -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --export=benchmark --export=memory \
		--allow-undefined --gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/corridor_exn_rt.wasm: src/corridor_exn_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/corridor_exn_rt.wasm Makefile
	$(WASM_MERGE) obj/core.wasm main obj/corridor_exn_rt.wasm env \
		--enable-gc --enable-exception-handling --enable-reference-types --enable-relaxed-simd \
		--enable-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-multivalue \
		--enable-extended-const --enable-mutable-globals -o $(TARGET)
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
