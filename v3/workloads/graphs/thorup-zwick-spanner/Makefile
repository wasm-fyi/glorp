CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -O3 -msimd128 -mrelaxed-simd -mtail-call -mbulk-memory \
                -msign-ext -mnontrapping-fptoint -mextended-const \
                -mmultivalue -mreference-types -fno-builtin -nostdlib \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) \
                -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' -DGLORP_HEAP_BYTES=8388608u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter
LDFLAGS  := --no-entry --allow-undefined --export=benchmark --export-memory --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/oracle.o obj/spanner.o obj/main.o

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

obj/oracle.o: src/oracle.cpp src/oracle.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/spanner.o: src/spanner.cpp src/oracle.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/oracle.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/tz_exn.wasm: src/tz_exn.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/tz_exn.wasm Makefile
	$(WASM_MERGE) --enable-exception-handling --enable-tail-call --enable-simd \
		--enable-relaxed-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-extended-const \
		--enable-reference-types --enable-multivalue --enable-mutable-globals \
		obj/core.wasm main obj/tz_exn.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
