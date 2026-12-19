CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MONO_DIR := ../../../../vendor/monocypher/src
AES_DIR  := ../../../../vendor/tiny-AES-c
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call \
                -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
                -I$(MONO_DIR) -I$(AES_DIR) -I$(XXH_DIR) \
                -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
                -DECB=1 -DCBC=0 -DCTR=0 -DAES128=1 \
                -DGLORP_HEAP_BYTES=4194304u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter -Wno-sign-compare
LDFLAGS  := --no-entry --allow-undefined --export=benchmark --export-memory \
            --lto-O3 --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/monocypher.o obj/aes.o obj/xxhash.o \
        obj/crypto.o obj/frames.o obj/engine.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/aes.o: $(AES_DIR)/aes.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/crypto.o: src/crypto.cpp src/quic.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/frames.o: src/frames.cpp src/quic.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/engine.o: src/engine.cpp src/quic.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/quic.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/quic_arenas.wasm: src/quic_arenas.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/quic_arenas.wasm Makefile
	$(WASM_MERGE) --all-features obj/core.wasm env obj/quic_arenas.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
