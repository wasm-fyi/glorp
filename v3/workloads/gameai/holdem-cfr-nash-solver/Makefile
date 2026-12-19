CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -mtail-call -msimd128 -mrelaxed-simd -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
	obj/cards.o obj/infoset.o obj/cfr_solver.o obj/exploitability.o obj/main.o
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

obj/cards.o: src/cards.cpp src/cards.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/infoset.o: src/infoset.cpp src/infoset.hpp src/cards.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cfr_solver.o: src/cfr_solver.cpp src/cfr_solver.hpp src/infoset.hpp src/cards.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/exploitability.o: src/exploitability.cpp src/exploitability.hpp src/infoset.hpp src/cards.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/cfr_solver.hpp src/exploitability.hpp src/infoset.hpp src/cards.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/cfr_v3.wasm: src/cfr_v3.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/cfr_v3.wasm Makefile
	$(WASM_MERGE) --enable-simd --enable-relaxed-simd --enable-tail-call \
		--enable-extended-const --enable-exception-handling --enable-reference-types \
		--enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int \
		--enable-multivalue --enable-mutable-globals \
		obj/cpp_part.wasm env obj/cfr_v3.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
