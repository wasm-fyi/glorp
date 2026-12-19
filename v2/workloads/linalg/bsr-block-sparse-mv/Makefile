CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -O2 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-DGLORP_HEAP_BYTES=8388608u

LDFLAGS := --target=wasm32 -O2 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

SRCS := \
	$(SHIM_DIR)/glorp_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c \
	src/bsr_assemble.c \
	src/bsr_spmv.c \
	src/main.c

HDRS := src/bsr.h

.PHONY: all clean

all: out.wasm

out.wasm: $(SRCS) $(HDRS) Makefile
	$(CC) $(CFLAGS) $(SRCS) -o out.wasm $(LDFLAGS)

clean:
	rm -rf out.wasm *.o obj
