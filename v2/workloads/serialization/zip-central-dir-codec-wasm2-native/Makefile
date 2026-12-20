C3C := c3c
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
C3FLAGS := compile-only --target wasm32 --use-stdlib=no --single-module=yes --emit-llvm -O2 -g0
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O2 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=1048576u \
	-DMINIZ_NO_STDIO -DMINIZ_NO_TIME -DMINIZ_NO_ARCHIVE_APIS -DMINIZ_NO_ZLIB_COMPATIBLE_NAMES -DNDEBUG \
	-Isrc -I../../../../vendor/miniz -I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := src/zip_types.c3 src/zip_codec.c3 src/corpus.c3 src/main.c3
MINIZ_DIR := ../../../../vendor/miniz
SHIM_DIR := ../../../../shared/wasm_shim
OBJS := c3_code.o glorp_shim.o miniz.o miniz_tdef.o miniz_tinfl.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	rm -rf obj llvm
	$(C3C) $(C3FLAGS) $(SRCS)
	$(CC) $(CFLAGS) -Wno-override-module -Wno-unused-command-line-argument -c llvm/wasm32/*.ll -o c3_code.o
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(MINIZ_DIR)/miniz.c -o miniz.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(MINIZ_DIR)/miniz_tdef.c -o miniz_tdef.o
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $(MINIZ_DIR)/miniz_tinfl.c -o miniz_tinfl.o
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj llvm *.o

clean:
	rm -rf $(TARGET) obj llvm *.o
