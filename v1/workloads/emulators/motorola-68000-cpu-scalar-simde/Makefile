CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR := ../../../../vendor/xxHash
CFLAGS := --target=wasm32 -mcpu=mvp -mno-simd128 -mno-relaxed-simd -I../../../../vendor/SIMDe -O3 -nostdlib -DXXH_INLINE_ALL -DXXH_NO_XXH3 -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -Isrc
LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic -Wl,--strip-all
SRCS := src/bus.c src/ea.c src/alu.c src/exec.c src/programs.c src/main.c $(SHIM_DIR)/glorp_shim.c
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/m68k.h
	$(CC) $(CFLAGS) $(LDFLAGS) -o $(TARGET) $(SRCS)

clean:
	rm -f $(TARGET) *.o
