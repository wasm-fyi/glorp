CC := /opt/homebrew/opt/llvm@18/bin/clang
CXX := /opt/homebrew/opt/llvm@18/bin/clang++
LD := /opt/homebrew/opt/llvm@18/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MONO_DIR := ../../../../vendor/monocypher/src

COMMON := --target=wasm32 -O3 -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=262144u \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MONO_DIR) -I$(MONO_DIR)/optional

CFLAGS := $(COMMON) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror

OBJS := obj/glorp_shim.o obj/monocypher.o obj/monocypher-ed25519.o obj/minisign.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c $(MONO_DIR)/monocypher.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/monocypher-ed25519.o: $(MONO_DIR)/optional/monocypher-ed25519.c $(MONO_DIR)/optional/monocypher-ed25519.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/minisign.o: src/minisign.cpp src/minisign.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/minisign.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export=memory \
		--export=c_verify_parse --export=c_check_key_id --export=c_get_key_id \
		--export=c_verify_primary_sig --export=c_verify_global_sig --export=c_zeroize_ctx \
		--gc-sections --strip-all $(OBJS) -o $@

obj/exn_verify.wasm: src/exn_verify.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/exn_verify.wasm Makefile
	$(WASM_MERGE) --all-features obj/cpp_part.wasm env obj/exn_verify.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
