CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
YYJSON_DIR := ../../../../vendor/yyjson/src

DEFINES := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM \
	-DYYJSON_DISABLE_WRITER=1 -DYYJSON_DISABLE_UTILS=1 -DYYJSON_DISABLE_FAST_FP_CONV=1
FILE_STUBS := '-Dfopen(a,b)=NULL' '-Dfclose(a)=0' '-Dfread(a,b,c,d)=0' '-Dfwrite(a,b,c,d)=0' '-Dfseek(a,b,c)=-1' '-Dftell(a)=-1'

COMMON := --target=wasm32 -O2 -fno-builtin -nostdlib $(DEFINES) \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(YYJSON_DIR)
CFLAGS := $(COMMON) -std=c11 $(FILE_STUBS) -Wall -Wextra
CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/yyjson.o obj/xxhash.o \
        obj/ast_json.o obj/vcgen.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/yyjson.o: $(YYJSON_DIR)/yyjson.c $(YYJSON_DIR)/yyjson.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/ast_json.o: src/ast_json.cpp src/hoare.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/vcgen.o: src/vcgen.cpp src/hoare.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/hoare.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/fol_gc.wasm: src/fol_gc.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/fol_gc.wasm
	$(WASM_MERGE) --enable-gc --enable-reference-types --enable-multivalue --enable-tail-call --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals \
		obj/cpp_part.wasm env obj/fol_gc.wasm env -o $@

clean:
	rm -rf obj $(TARGET)
