CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm64 -Os \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra \
	-DGLORP_HEAP_BYTES=4194304u \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/fluid3d.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/fluid3d.o: src/fluid3d.c src/fluid3d.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/fluid3d.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
