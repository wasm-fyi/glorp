CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O2 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -DNDEBUG \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR)
CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/kiss_fft.o \
	obj/cahn_hilliard.o \
	obj/diagnostics.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kiss_fft.o: $(KISSFFT_DIR)/kiss_fft.c $(KISSFFT_DIR)/kiss_fft.h | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/cahn_hilliard.o: src/cahn_hilliard.cpp src/cahn_hilliard.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/diagnostics.o: src/diagnostics.cpp src/diagnostics.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/cahn_hilliard.hpp src/diagnostics.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)

clean:
	rm -rf obj $(TARGET)
