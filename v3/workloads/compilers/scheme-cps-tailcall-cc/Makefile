CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang

COMMON_FLAGS := --target=wasm32 -Os -mtail-call -msimd128 -mrelaxed-simd \
                -mextended-const -mbulk-memory -msign-ext -mnontrapping-fptoint \
                -mreference-types -mmultivalue -nostdlib \
                -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include \
                -I../../../../vendor/xxHash

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter
CFLAGS   := $(COMMON_FLAGS) -DXXH_NO_STDLIB -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0'
LDFLAGS  := -Wl,--no-entry -Wl,--export-dynamic

CXX_SRCS := src/lexer.cpp src/sexpr.cpp src/cps.cpp src/closure.cpp \
            src/wasm_asm.cpp src/cps_vm.cpp src/programs.cpp src/main.cpp
C_SRCS   := ../../../../shared/wasm_shim/glorp_shim.c \
            ../../../../shared/wasm_shim/glorp_math_fmt.c \
            ../../../../vendor/xxHash/xxhash.c

OBJS := lexer.o sexpr.o cps.o closure.o wasm_asm.o cps_vm.o programs.o main.o \
        glorp_shim.o glorp_math_fmt.o xxhash.o

.PHONY: all clean

all: out.wasm

out.wasm: $(CXX_SRCS) $(C_SRCS) src/arena.hpp src/sexpr.hpp src/cps.hpp src/closure.hpp src/wasm_asm.hpp src/cps_vm.hpp src/programs.hpp
	$(CXX) $(CXXFLAGS) -c src/lexer.cpp -o lexer.o
	$(CXX) $(CXXFLAGS) -c src/sexpr.cpp -o sexpr.o
	$(CXX) $(CXXFLAGS) -c src/cps.cpp -o cps.o
	$(CXX) $(CXXFLAGS) -c src/closure.cpp -o closure.o
	$(CXX) $(CXXFLAGS) -c src/wasm_asm.cpp -o wasm_asm.o
	$(CXX) $(CXXFLAGS) -c src/cps_vm.cpp -o cps_vm.o
	$(CXX) $(CXXFLAGS) -c src/programs.cpp -o programs.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(CC)  $(CFLAGS)   -c ../../../../shared/wasm_shim/glorp_shim.c -o glorp_shim.o
	$(CC)  $(CFLAGS)   -c ../../../../shared/wasm_shim/glorp_math_fmt.c -o glorp_math_fmt.o
	$(CC)  $(CFLAGS)   -c ../../../../vendor/xxHash/xxhash.c -o xxhash.o
	$(CXX) $(COMMON_FLAGS) $(LDFLAGS) $(OBJS) -o $@
	rm -f $(OBJS)

clean:
	rm -f $(OBJS) out.wasm
