CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
PHR_DIR  := ../../../../vendor/picohttpparser
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -flto -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -mmultivalue -mreference-types -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=2097152u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -Isrc/include -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(PHR_DIR) -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON) -std=c11 -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/picohttpparser.o obj/xxhash.o \
        obj/regex_compile.o obj/nfa_dfa_engine.o obj/waf_corpus.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/picohttpparser.o: $(PHR_DIR)/picohttpparser.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/regex_compile.o: src/regex_compile.cpp src/waf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/nfa_dfa_engine.o: src/nfa_dfa_engine.cpp src/waf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/waf_corpus.o: src/waf_corpus.cpp src/waf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/waf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory \
		--gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/dfa_arenas.wasm: src/dfa_arenas.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/dfa_arenas.wasm Makefile
	$(WASM_MERGE) --all-features obj/cpp_part.wasm env obj/dfa_arenas.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
