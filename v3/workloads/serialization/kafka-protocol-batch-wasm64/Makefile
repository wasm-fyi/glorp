CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
MINIZ_DIR := ../../../../vendor/miniz
LZ4_DIR := ../../../../vendor/lz4/lib

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MINIZ_DIR) -I$(LZ4_DIR)
DEFINES := -DGLORP_HEAP_BYTES=4194304u \
	-DMINIZ_NO_STDIO -DMINIZ_NO_ARCHIVE_APIS -DMINIZ_NO_TIME -DMINIZ_NO_ZLIB_APIS \
	-DXXH_NAMESPACE=LZ4_ -DLZ4F_HEAPMODE=1

CFLAGS := --target=wasm64 -Oz -std=c11 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/miniz.o \
	obj/miniz_tdef.o \
	obj/miniz_tinfl.o \
	obj/lz4.o \
	obj/lz4hc.o \
	obj/lz4frame.o \
	obj/xxhash.o \
	obj/crc32c.o \
	obj/kafka_batch.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/miniz.o: $(MINIZ_DIR)/miniz.c | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/miniz_tdef.o: $(MINIZ_DIR)/miniz_tdef.c | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/miniz_tinfl.o: $(MINIZ_DIR)/miniz_tinfl.c | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/lz4.o: $(LZ4_DIR)/lz4.c | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/lz4hc.o: $(LZ4_DIR)/lz4hc.c | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/lz4frame.o: $(LZ4_DIR)/lz4frame.c | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/xxhash.o: $(LZ4_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-function -c $< -o $@

obj/crc32c.o: src/crc32c.c src/crc32c.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kafka_batch.o: src/kafka_batch.c src/kafka_batch.h src/crc32c.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/kafka_batch.h src/crc32c.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
