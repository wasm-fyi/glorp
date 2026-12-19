CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MD4C_DIR := ../../../../vendor/md4c/src
XXH_DIR  := ../../../../vendor/xxHash

COMMON := --target=wasm32 -O3 -flto -mbulk-memory -msign-ext -mnontrapping-fptoint \
          -mtail-call -mmultivalue -mreference-types -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MD4C_DIR) -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON) -std=c11 -Wno-unused-parameter

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/md4c.o obj/xxhash.o \
        obj/ast_builder.o obj/html_sanitizer.o obj/corpus.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/md4c.o: $(MD4C_DIR)/md4c.c $(MD4C_DIR)/md4c.h src/md4c_compat.h | obj
	$(CC) $(CFLAGS) -include src/md4c_compat.h -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ast_builder.o: src/ast_builder.cpp src/sanitizer.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/html_sanitizer.o: src/html_sanitizer.cpp src/sanitizer.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.cpp src/sanitizer.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/sanitizer.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory \
		--gc-sections --strip-all -z stack-size=262144 $(OBJS) -o $@

obj/md_exn.wasm: src/md_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/md_exn.wasm Makefile
	$(WASM_MERGE) --all-features obj/cpp_part.wasm env obj/md_exn.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
