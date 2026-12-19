CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -nostdlib \
                -Isrc -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/xxHash -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
                -DGLORP_HEAP_BYTES=2097152u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all -Wl,-z,stack-size=262144

OBJS := obj/pack.o obj/microkernel.o obj/gemm.o obj/main.o \
        obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/pack.o: src/pack.cpp src/gemm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/microkernel.o: src/microkernel.cpp src/gemm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/gemm.o: src/gemm.cpp src/gemm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/gemm.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: ../../../../vendor/xxHash/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

$(TARGET): $(OBJS)
	$(CXX) --target=wasm32 -nostdlib $(LDFLAGS) $(OBJS) -o $@
	rm -rf obj
	wasm-tools validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
