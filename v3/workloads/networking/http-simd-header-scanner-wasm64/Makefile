CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
PICO_DIR := ../../../../vendor/picohttpparser
XXH_DIR  := ../../../../vendor/xxHash

INCLUDES := -Isrc -Isrc/shim_inc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(PICO_DIR) -I$(XXH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=1048576u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

COMMON_FLAGS := --target=wasm64 -O2 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	$(INCLUDES) $(DEFINES)

CFLAGS        := $(COMMON_FLAGS) -std=c11 -Wall -Wextra -Wno-unused-parameter
VENDOR_CFLAGS := $(COMMON_FLAGS) -std=c11 -w
CXXFLAGS      := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/picohttpparser.o \
	obj/simd_http_scanner.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/picohttpparser.o: $(PICO_DIR)/picohttpparser.c $(PICO_DIR)/picohttpparser.h | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/simd_http_scanner.o: src/simd_http_scanner.cpp src/simd_http_scanner.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/simd_http_scanner.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
