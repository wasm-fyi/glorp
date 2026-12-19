CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
PHR_DIR := ../../../../vendor/picohttpparser

COMMON := --target=wasm32 -Oz -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultimemory \
	-fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM -DXXH_NO_XXH3 '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(PHR_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/picohttpparser.o \
	obj/verifier.o obj/simd_acl.o obj/vm.o obj/programs.o obj/packets.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/picohttpparser.o: $(PHR_DIR)/picohttpparser.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-sign-compare -c $< -o $@

obj/verifier.o: src/verifier.cpp src/ebpf_isa.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/simd_acl.o: src/simd_acl.cpp src/ebpf_isa.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/vm.o: src/vm.cpp src/ebpf_isa.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/programs.o: src/programs.cpp src/ebpf_isa.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/packets.o: src/packets.cpp src/ebpf_isa.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/ebpf_isa.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/xdp_arenas.wasm: src/xdp_arenas.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/xdp_arenas.wasm
	$(WASM_MERGE) obj/core.wasm env obj/xdp_arenas.wasm env \
		--enable-multimemory --enable-tail-call --enable-simd --enable-relaxed-simd \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-extended-const --enable-mutable-globals -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
