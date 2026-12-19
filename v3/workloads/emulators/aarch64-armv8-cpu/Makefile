CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O2 \
	-msimd128 -mrelaxed-simd -mbulk-memory -mextended-const \
	-msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-nostdlib -fno-builtin \
	-Wall -Wextra -Werror \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) \
	-DXXH_NO_STDLIB -DXXH_INLINE_ALL -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all -Wl,--gc-sections

SRCS := \
	$(SHIM_DIR)/glorp_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c \
	src/decode_alu.c \
	src/decode_mem.c \
	src/decode_neon.c \
	src/programs.c \
	src/main.c

HDRS := src/aarch64.h

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CC) $(CFLAGS) -o $@ $(SRCS)
	wasm-tools validate --features=wasm3 $@

clean:
	rm -f out.wasm *.o
