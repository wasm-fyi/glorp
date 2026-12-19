CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -fno-builtin \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR) \
	-DXXH_NO_STDLIB -DXXH_INLINE_ALL \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all -Wl,--gc-sections

SRCS := \
	$(SHIM_DIR)/glorp_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c \
	src/galaxy.c \
	src/morton.c \
	src/octree.c \
	src/gravity.c \
	src/integrator.c \
	src/main.c

HDRS := src/sim.h

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CC) $(CFLAGS) -o $@ $(SRCS)

clean:
	rm -f out.wasm *.o
