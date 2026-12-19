CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -fno-builtin \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) \
	-DXXH_NO_STDLIB -DXXH_INLINE_ALL -DXXH_VECTOR=XXH_SCALAR -DXXH_NO_XXH3 -D'XXH_HAS_INCLUDE(x)=0' \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all -Wl,--gc-sections

SRCS := \
	$(SHIM_DIR)/glorp_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c \
	src/solar.c \
	src/verlet.c \
	src/main.c

HDRS := src/nbody.h

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CC) $(CFLAGS) -o $@ $(SRCS)

clean:
	rm -f out.wasm *.o
