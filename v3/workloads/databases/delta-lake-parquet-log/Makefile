LDC := ldc2
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
YYJSON_DIR := ../../../../vendor/yyjson/src
LZ4_DIR    := ../../../../vendor/lz4/lib
XXHASH_DIR := ../../../../vendor/xxHash

DFLAGS := -mtriple=wasm64-unknown-unknown-wasm -betterC \
          -mattr=+simd128,+bulk-memory,+sign-ext,+nontrapping-fptoint \
          --release --boundscheck=off -O3

FILE_STUBS := '-Dfopen(a,b)=NULL' '-Dfclose(a)=0' '-Dfread(a,b,c,d)=0' '-Dfwrite(a,b,c,d)=0' '-Dfseek(a,b,c)=-1' '-Dftell(a)=-1'

CFLAGS := --target=wasm64 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mextended-const \
          -nostdlib -fno-builtin \
          -DGLORP_HEAP_BYTES=16777216u -DXXH_NO_STREAM -DXXH_NO_XXH3 \
          -DYYJSON_DISABLE_FAST_FP_CONV=1 -DYYJSON_DISABLE_NON_STANDARD=1 $(FILE_STUBS) \
          -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(YYJSON_DIR) -I$(LZ4_DIR) -I$(XXHASH_DIR)

DSRCS  := src/delta_types.d src/json_log.d src/snapshot.d src/occ.d src/main.d
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(DSRCS) src/yyjson_bridge.c Makefile
	mkdir -p obj
	$(LDC) $(DFLAGS) -c -of=obj/delta_d.o $(DSRCS)
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_shim.c -o obj/glorp_shim.o
	$(CC) $(CFLAGS) -std=c11 -c $(SHIM_DIR)/glorp_math_fmt.c -o obj/glorp_math_fmt.o
	$(CC) $(CFLAGS) -std=c11 -w -c $(YYJSON_DIR)/yyjson.c -o obj/yyjson.o
	$(CC) $(CFLAGS) -std=c11 -c $(LZ4_DIR)/lz4.c -o obj/lz4.o
	$(CC) $(CFLAGS) -std=c11 -c $(XXHASH_DIR)/xxhash.c -o obj/xxhash.o
	$(CC) $(CFLAGS) -std=c11 -Wall -Wextra -Werror -c src/yyjson_bridge.c -o obj/yyjson_bridge.o
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all -o $(TARGET) \
		obj/delta_d.o obj/glorp_shim.o obj/glorp_math_fmt.o obj/yyjson.o obj/lz4.o obj/xxhash.o obj/yyjson_bridge.o
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
