CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
KISS_DIR := ../../../../vendor/kissfft

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISS_DIR)
DEFINES := -DGLORP_HEAP_BYTES=4194304u -Dkiss_fft_scalar=float

COMMON_FLAGS := --target=wasm32 -Os \
	-msimd128 -mrelaxed-simd -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mextended-const -fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

CFLAGS := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
KISS_CFLAGS := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter -Wno-sign-compare
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/kiss_fft.o \
        obj/fft_ops.o obj/log_polar.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kiss_fft.o: $(KISS_DIR)/kiss_fft.c $(KISS_DIR)/kiss_fft.h | obj
	$(CC) $(KISS_CFLAGS) -c $< -o $@

obj/%.o: src/%.cpp src/phase_corr.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): Makefile $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
