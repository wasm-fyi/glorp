CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -fwasm-exceptions -mllvm -wasm-use-legacy-eh=false \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR)

CXXFLAGS_RT  := $(COMMON) -std=c++20 -fno-rtti -Wall -Wextra -Werror
CXXFLAGS_LTO := $(COMMON) -flto -std=c++20 -fno-rtti -Wall -Wextra -Werror
CFLAGS       := $(COMMON) -flto -std=c11

OBJS := obj/glorp_shim.o obj/xxhash.o obj/wasm_eh_tag.o obj/wasm_eh_rt.o \
        obj/tx_store.o obj/parser_vm.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/wasm_eh_tag.o: src/wasm_eh_tag.s | obj
	$(CC) --target=wasm32 -c $< -o $@

obj/wasm_eh_rt.o: src/wasm_eh_rt.cpp | obj
	$(CXX) $(CXXFLAGS_RT) -c $< -o $@

obj/tx_store.o: src/tx_store.cpp src/tx_store.hpp | obj
	$(CXX) $(CXXFLAGS_LTO) -c $< -o $@

obj/parser_vm.o: src/parser_vm.cpp src/parser_vm.hpp src/tx_store.hpp | obj
	$(CXX) $(CXXFLAGS_LTO) -c $< -o $@

obj/main.o: src/main.cpp src/parser_vm.hpp src/tx_store.hpp | obj
	$(CXX) $(CXXFLAGS_LTO) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mllvm -wasm-enable-eh -mllvm -wasm-use-legacy-eh=false \
		--no-entry --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
