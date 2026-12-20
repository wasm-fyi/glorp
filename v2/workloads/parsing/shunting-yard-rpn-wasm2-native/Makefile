CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor/tinyexpr

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp \
	-fno-builtin -nostdlib -ffunction-sections -fdata-sections \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)

CFLAGS := $(COMMON_FLAGS) -Wno-unused-parameter -Wno-implicit-fallthrough
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/tinyexpr.o \
	obj/te_compat.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/rpn.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/tinyexpr.o: $(VENDOR_DIR)/tinyexpr.c src/te_compat.h | obj
	$(CC) $(CFLAGS) -DTE_POW_FROM_RIGHT -include src/te_compat.h -c $< -o $@

obj/te_compat.o: src/te_compat.c src/te_compat.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/rpn.o: src/rpn.cpp src/rpn.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/rpn.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
