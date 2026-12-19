CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O2 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/domain.o \
	obj/cfg.o \
	obj/analyzer.o \
	obj/corpus.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/domain.o: src/domain.c src/domain.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/cfg.o: src/cfg.c src/cfg.h src/domain.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/analyzer.o: src/analyzer.c src/analyzer.h src/cfg.h src/domain.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.c src/cfg.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/analyzer.h src/cfg.h src/domain.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --enable-simd --enable-bulk-memory --enable-sign-ext \
		--enable-nontrapping-float-to-int --enable-reference-types \
		--enable-multivalue --enable-mutable-globals \
		-O2 $(TARGET) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
