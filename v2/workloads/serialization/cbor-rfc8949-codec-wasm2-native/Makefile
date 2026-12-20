CC := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_DIR := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -DXXH_VECTOR=0 -O3 -mcpu=mvp -fno-builtin -nostdlib \
	-ffunction-sections -fdata-sections \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_DIR)

VENDOR_CFLAGS := $(COMMON_FLAGS) -DXXH_NO_STREAM -DXXH_NO_XXH3 -Wno-unused-parameter
SRC_CFLAGS := $(COMMON_FLAGS) -Wall -Wextra -Werror
LDFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -DXXH_VECTOR=0 -nostdlib -Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all

OBJS := \
	obj/xxhash.o \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/cbor_enc.o \
	obj/cbor_dec.o \
	obj/cbor_canon.o \
	obj/corpus.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/xxhash.o: $(VENDOR_DIR)/xxhash.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/cbor_enc.o: src/cbor_enc.c src/cbor.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/cbor_dec.o: src/cbor_dec.c src/cbor.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/cbor_canon.o: src/cbor_canon.c src/cbor.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/corpus.o: src/corpus.c src/cbor.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/cbor.h | obj
	$(CC) $(SRC_CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
