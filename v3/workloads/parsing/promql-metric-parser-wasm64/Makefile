CC := /opt/homebrew/opt/llvm@20/bin/clang
CXX := /opt/homebrew/opt/llvm@20/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash
REGEX_DIR := ../../../../vendor/tiny-regex-c

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) -I$(REGEX_DIR)
DEFINES := -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STDLIB -DXXH_STATIC_LINKING_ONLY -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0 -DRE_DOT_MATCHES_NEWLINE=0

COMMON_FLAGS := --target=wasm64 -O3 \
	-msimd128 -mnontrapping-fptoint -mbulk-memory -msign-ext -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

CFLAGS := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/xxhash.o \
	obj/re.o \
	obj/lexer.o \
	obj/parser.o \
	obj/matcher.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/re.o: $(REGEX_DIR)/re.c $(REGEX_DIR)/re.h | obj
	$(CC) $(CFLAGS) -D'printf(...)=0' -Wno-unused-function -Wno-sign-compare -c $< -o $@

obj/lexer.o: src/lexer.cpp src/lexer.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/parser.o: src/parser.cpp src/parser.hpp src/ast.hpp src/lexer.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/matcher.o: src/matcher.cpp src/matcher.hpp src/ast.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/parser.hpp src/matcher.hpp src/ast.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
