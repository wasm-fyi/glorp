CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const -nostdlib \
                -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/stb -I../../../../vendor/qoi

CFLAGS := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic

SHIM_SRCS := ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
CXX_SRCS := src/xyb_color.cpp src/gaborish.cpp src/adaptive_quant.cpp \
            src/vardct_transform.cpp src/cfl_quant_entropy.cpp src/main.cpp

SHIM_OBJS := glorp_shim.o glorp_math_fmt.o
CXX_OBJS := xyb_color.o gaborish.o adaptive_quant.o vardct_transform.o cfl_quant_entropy.o main.o

.PHONY: all clean

all: out.wasm

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $< -o $@

%.o: src/%.cpp src/jxl_types.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

out.wasm: $(SHIM_OBJS) $(CXX_OBJS)
	$(CXX) $(COMMON_FLAGS) $(LDFLAGS) $(SHIM_OBJS) $(CXX_OBJS) -o $@
	rm -f $(SHIM_OBJS) $(CXX_OBJS)

clean:
	rm -f $(SHIM_OBJS) $(CXX_OBJS) out.wasm
