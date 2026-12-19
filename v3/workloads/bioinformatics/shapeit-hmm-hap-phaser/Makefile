CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash
LZ4_DIR  := ../../../../vendor/lz4/lib

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
                -DLZ4_MEMORY_USAGE=12 \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(LZ4_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter -Wno-sign-compare
LDFLAGS  := --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/lz4.o \
        obj/panel_codec.o obj/pbwt.o obj/hmm_tailcall.o obj/evaluation.o obj/main.o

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

obj/lz4.o: $(LZ4_DIR)/lz4.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/panel_codec.o: src/panel_codec.cpp src/phaser.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/pbwt.o: src/pbwt.cpp src/phaser.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/hmm_tailcall.o: src/hmm_tailcall.cpp src/phaser.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/evaluation.o: src/evaluation.cpp src/phaser.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/phaser.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
