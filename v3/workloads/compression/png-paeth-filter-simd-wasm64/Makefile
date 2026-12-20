CC := /opt/homebrew/opt/llvm@20/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
MINIZ_DIR := ../../../../vendor/miniz

CFLAGS := --target=wasm64 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -std=c11 -Wall -Wextra \
	-DMINIZ_NO_STDIO -DMINIZ_NO_ARCHIVE_APIS -DMINIZ_NO_TIME -DMINIZ_NO_ZLIB_APIS \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MINIZ_DIR)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/miniz.o \
	obj/miniz_tdef.o \
	obj/miniz_tinfl.o \
	obj/png_filter.o \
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

obj/miniz.o: $(MINIZ_DIR)/miniz.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-unused-function -c $< -o $@

obj/miniz_tdef.o: $(MINIZ_DIR)/miniz_tdef.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-unused-function -c $< -o $@

obj/miniz_tinfl.o: $(MINIZ_DIR)/miniz_tinfl.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Wno-unused-function -c $< -o $@

obj/png_filter.o: src/png_filter.c src/png_filter.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/png_filter.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
