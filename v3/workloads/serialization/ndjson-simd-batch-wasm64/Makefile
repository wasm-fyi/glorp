CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
YYJSON_DIR := ../../../../vendor/yyjson/src
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(YYJSON_DIR) -I$(XXHASH_DIR)
DEFINES := -DGLORP_HEAP_BYTES=8388608u -DYYJSON_DISABLE_UTILS=1 -DXXH_NO_STDLIB -D'XXH_HAS_INCLUDE(x)=0' -DXXH_VECTOR=0
FILE_STUBS := '-Dfopen(a,b)=NULL' '-Dfclose(a)=0' '-Dfread(a,b,c,d)=0' '-Dfwrite(a,b,c,d)=0' '-Dfseek(a,b,c)=-1' '-Dftell(a)=-1'

CFLAGS := --target=wasm64 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DNDEBUG $(INCLUDES) $(DEFINES) $(FILE_STUBS)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := \
	src/glorp64_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c \
	$(YYJSON_DIR)/yyjson.c \
	$(XXHASH_DIR)/xxhash.c \
	src/ndjson_simd.c \
	src/main.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/ndjson_simd.h Makefile
	mkdir -p obj
	for f in $(SRCS); do \
		base=$$(basename $$f .c); \
		$(CC) $(CFLAGS) -Wno-unused-function -Wno-unused-parameter -c $$f -o obj/$$base.o; \
	done
	$(LD) -mwasm64 $(LDFLAGS) obj/*.o -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET) *.o
