CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

COMMON_FLAGS := --target=wasm32 -Oz \
	-msimd128 -mrelaxed-simd -mbulk-memory -mextended-const -mtail-call \
	-msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-nostdlib -fno-builtin \
	-I../../../../shared/wasm_shim \
	-I../../../../shared/wasm_shim/include \
	-I../../../../vendor/xxHash \
	-DXXH_NO_STDLIB -DXXH_INLINE_ALL -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0'

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS)
LDFLAGS  := -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all -Wl,--gc-sections

CPP_SRCS := src/scheduler.cpp src/trace_gen.cpp src/main.cpp
C_SRCS   := ../../../../shared/wasm_shim/glorp_shim.c ../../../../shared/wasm_shim/glorp_math_fmt.c
OBJS     := scheduler.o trace_gen.o main.o glorp_shim.o glorp_math_fmt.o

.PHONY: all clean

all: out.wasm

scheduler.o: src/scheduler.cpp src/hbm2.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

trace_gen.o: src/trace_gen.cpp src/hbm2.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

main.o: src/main.cpp src/hbm2.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c
	$(CC) $(CFLAGS) -c $< -o $@

glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c
	$(CC) $(CFLAGS) -c $< -o $@

out.wasm: $(OBJS) Makefile
	$(CXX) --target=wasm32 -nostdlib $(LDFLAGS) $(OBJS) -o $@
	rm -f $(OBJS)
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f $(OBJS) out.wasm
