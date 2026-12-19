CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -Os -mtail-call -mbulk-memory -msign-ext \
                -mnontrapping-fptoint -mextended-const -mmultivalue -mreference-types \
                -fno-builtin -nostdlib \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
                -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' -DGLORP_HEAP_BYTES=4194304u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=65536

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/compiler.o obj/cps_vm.o obj/corpus.o obj/main.o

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

obj/compiler.o: src/compiler.cpp src/cps_regex.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cps_vm.o: src/cps_vm.cpp src/cps_regex.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.cpp src/cps_regex.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/cps_regex.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
