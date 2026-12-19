CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

DEFINES      := -DGLORP_HEAP_BYTES=4194304u
COMMON_FLAGS := --target=wasm32 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint \
	-fno-math-errno -fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS       := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm
OBJS   := glorp_shim.o glorp_math_fmt.o decoder.o compiler.o vm.o main.o

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o $@

decoder.o: src/decoder.cpp src/module.hpp src/leb128.hpp src/wasm_types.hpp
	$(CXX) $(CXXFLAGS) -c src/decoder.cpp -o $@

compiler.o: src/compiler.cpp src/module.hpp src/leb128.hpp src/wasm_types.hpp
	$(CXX) $(CXXFLAGS) -c src/compiler.cpp -o $@

vm.o: src/vm.cpp src/vm.hpp src/module.hpp src/wasm_types.hpp
	$(CXX) $(CXXFLAGS) -c src/vm.cpp -o $@

main.o: src/main.cpp src/vm.hpp src/module.hpp src/wasm_types.hpp src/guest_modules.hpp
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o $@

$(TARGET): Makefile $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features -Oz $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
