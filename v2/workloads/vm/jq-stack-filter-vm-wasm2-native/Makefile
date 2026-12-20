CXX      := /opt/homebrew/opt/llvm/bin/clang++
CC       := /opt/homebrew/opt/llvm/bin/clang
LLVM_LINK := /opt/homebrew/opt/llvm/bin/llvm-link
OPT      := /opt/homebrew/opt/llvm/bin/opt
LLC      := /opt/homebrew/opt/llvm/bin/llc
WASM_LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
YYJSON_DIR := ../../../../vendor/yyjson/src

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(YYJSON_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DYYJSON_DISABLE_WRITER=1 -DYYJSON_DISABLE_UTILS=1 -DYYJSON_DISABLE_FAST_FP_CONV=1
FILE_STUBS := '-Dfopen(a,b)=NULL' '-Dfclose(a)=0' '-Dfread(a,b,c,d)=0' '-Dfwrite(a,b,c,d)=0' '-Dfseek(a,b,c)=-1' '-Dftell(a)=-1'

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -flto -mcpu=mvp -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS       := $(COMMON_FLAGS) -std=c11 $(FILE_STUBS)

LTO_BCS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/yyjson.o \
	obj/jv.o \
	obj/vm.o \
	obj/programs.o \
	obj/main.o

OBJS := $(LTO_BCS) obj/rt_compat.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/rt_compat.o: src/rt_compat.c | obj
	$(CC) $(CFLAGS) -fno-lto -c $< -o $@

obj/yyjson.o: $(YYJSON_DIR)/yyjson.c $(YYJSON_DIR)/yyjson.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/jv.o: src/jv.cpp src/jv.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/vm.o: src/vm.cpp src/vm.hpp src/jv.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/programs.o: src/programs.cpp src/programs.hpp src/vm.hpp src/jv.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/programs.hpp src/vm.hpp src/jv.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LLVM_LINK) $(LTO_BCS) -o obj/linked.bc
	$(OPT) -O3 -mtriple=wasm32-unknown-unknown -mcpu=mvp obj/linked.bc -o obj/opt.bc
	$(LLC) -O3 -mtriple=wasm32-unknown-unknown -mcpu=mvp -mattr=-sign-ext,-bulk-memory,-nontrapping-fptoint,-mutable-globals,-multivalue,-reference-types -filetype=obj obj/opt.bc -o obj/lto.o
	$(WASM_LD) --no-entry --export=benchmark --gc-sections --strip-all obj/lto.o obj/rt_compat.o -o $(TARGET)
	wasm-opt --enable-simd --enable-bulk-memory --enable-sign-ext --enable-nontrapping-float-to-int --enable-mutable-globals --enable-multivalue --enable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
