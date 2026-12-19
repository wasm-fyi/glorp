CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -flto -mtail-call -mbulk-memory -msign-ext \
                -mnontrapping-fptoint -mmultivalue -mreference-types \
                -fno-builtin -nostdlib \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
                -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' \
                -DGLORP_HEAP_BYTES=2097152u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter
LDFLAGS  := --no-entry --allow-undefined --export=benchmark --export=rtmp_parse_record_inner \
            --export-memory --lto-O3 --gc-sections --strip-all -z stack-size=131072

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/amf0.o obj/chunk_stream.o obj/corpus.o obj/main.o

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

obj/amf0.o: src/amf0.cpp src/rtmp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/chunk_stream.o: src/chunk_stream.cpp src/rtmp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.cpp src/rtmp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/rtmp.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/rtmp_exn.wasm: src/rtmp_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/rtmp_exn.wasm Makefile
	$(WASM_MERGE) --all-features obj/core.wasm env obj/rtmp_exn.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
