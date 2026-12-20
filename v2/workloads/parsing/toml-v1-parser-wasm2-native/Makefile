CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor/tomlc99

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O2 -mcpu=mvp \
	-fno-builtin -nostdlib -ffunction-sections -fdata-sections \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)

CFLAGS := $(COMMON_FLAGS) -Wno-unused-parameter -Wno-implicit-fallthrough
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/toml.o \
	obj/toml_compat.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/toml_v1.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/toml.o: $(VENDOR_DIR)/toml.c src/toml_compat.h | obj
	$(CC) $(CFLAGS) -include src/toml_compat.h -c $< -o $@

obj/toml_compat.o: src/toml_compat.c src/toml_compat.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/toml_v1.o: src/toml_v1.cpp src/toml_v1.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/toml_v1.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
