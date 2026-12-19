CC := /opt/homebrew/opt/llvm/bin/clang
SHIM_DIR := ../../../../shared/wasm_shim
VENDOR_XXHASH := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -Os \
	-mbulk-memory -mreference-types -msign-ext -mnontrapping-fptoint -mmultivalue -mmutable-globals \
	-nostdlib -fno-exceptions \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(VENDOR_XXHASH) -Isrc \
	-DXXH_NO_STDLIB

LDFLAGS := -Wl,--no-entry -Wl,--export-dynamic -Wl,--strip-all

SRCS := \
	src/fb_builder.c \
	src/fb_verifier.c \
	src/fb_reader.c \
	src/scene_schema.c \
	src/main.c \
	$(SHIM_DIR)/glorp_shim.c \
	$(VENDOR_XXHASH)/xxhash.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/fb_types.h src/fb_builder.h src/fb_verifier.h src/fb_reader.h src/scene_schema.h Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $(SRCS)
	rm -f *.o

clean:
	rm -f $(TARGET) *.o
