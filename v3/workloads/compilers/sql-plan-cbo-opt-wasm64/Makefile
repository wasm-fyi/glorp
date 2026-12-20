CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
YYJSON_DIR := ../../../../vendor/yyjson/src
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(YYJSON_DIR) -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=16777216u -DYYJSON_DISABLE_WRITER=1 -DYYJSON_DISABLE_UTILS=1 -DYYJSON_DISABLE_FAST_FP_CONV=1 -DXXH_NO_STDLIB -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0
FILE_STUBS := '-Dfopen(a,b)=NULL' '-Dfclose(a)=0' '-Dfread(a,b,c,d)=0' '-Dfwrite(a,b,c,d)=0' '-Dfseek(a,b,c)=-1' '-Dftell(a)=-1'

COMMON_FLAGS := --target=wasm64 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

CFLAGS := $(COMMON_FLAGS) -std=c11 $(FILE_STUBS)
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/yyjson.o \
	obj/xxhash.o \
	obj/catalog.o \
	obj/query.o \
	obj/selinger_dp.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/yyjson.o: $(YYJSON_DIR)/yyjson.c $(YYJSON_DIR)/yyjson.h | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/xxhash.o: $(XXHASH_DIR)/xxhash.c $(XXHASH_DIR)/xxhash.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/catalog.o: src/catalog.cpp src/catalog.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/query.o: src/query.cpp src/query.hpp src/catalog.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/selinger_dp.o: src/selinger_dp.cpp src/selinger_dp.hpp src/query.hpp src/catalog.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/selinger_dp.hpp src/query.hpp src/catalog.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
