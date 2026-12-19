CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
CFLAGS := --target=wasm32 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all

SRCS := \
	$(SHIM_DIR)/glorp_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c \
	src/qz_kernels.c \
	src/qz_reduce.c \
	src/qz_iterate.c \
	src/qz_eigvec.c \
	src/main.c

HDRS := src/qz_types.h

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CC) $(CFLAGS) -o $@ $(SRCS)

clean:
	rm -f out.wasm *.o
