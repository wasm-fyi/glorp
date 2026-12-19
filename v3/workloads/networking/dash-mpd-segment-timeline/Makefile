CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
PUGI_DIR := ../../../../vendor/pugixml/src
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O2 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-DPUGIXML_NO_STL -DPUGIXML_NO_EXCEPTIONS \
	-Isrc -Isrc/shim_cpp -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(PUGI_DIR) -I$(XXH_DIR)

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -fno-use-cxa-atexit -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o obj/pugixml.o \
        obj/mpd.o obj/main.o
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

obj/pugixml.o: $(PUGI_DIR)/pugixml.cpp | obj
	$(CXX) $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -fno-use-cxa-atexit -w -c $< -o $@

obj/mpd.o: src/mpd.cpp src/mpd.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/mpd.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/cpp_part.wasm: $(OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@

obj/mpd_exn_guard.wasm: src/mpd_exn_guard.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/cpp_part.wasm obj/mpd_exn_guard.wasm Makefile
	$(WASM_MERGE) --enable-exception-handling --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-multivalue --enable-mutable-globals \
		--enable-reference-types \
		obj/cpp_part.wasm env obj/mpd_exn_guard.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
