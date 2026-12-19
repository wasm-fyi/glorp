CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

DEFINES      := -DGLORP_HEAP_BYTES=1048576u
COMMON_FLAGS := --target=wasm32 -Os -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint \
	-fno-math-errno -fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS       := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm
OBJS   := glorp_shim.o glorp_math_fmt.o classes_lo.o classes_hi.o dispatch_bench.o main.o

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o $@

classes_lo.o: src/classes_lo.cpp src/classes.hpp src/vtable.hpp
	$(CXX) $(CXXFLAGS) -c src/classes_lo.cpp -o $@

classes_hi.o: src/classes_hi.cpp src/classes.hpp src/vtable.hpp
	$(CXX) $(CXXFLAGS) -c src/classes_hi.cpp -o $@

dispatch_bench.o: src/dispatch_bench.cpp src/dispatch_bench.hpp src/classes.hpp src/vtable.hpp
	$(CXX) $(CXXFLAGS) -c src/dispatch_bench.cpp -o $@

main.o: src/main.cpp src/dispatch_bench.hpp src/classes.hpp src/vtable.hpp
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o $@

$(TARGET): Makefile $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -Os $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
