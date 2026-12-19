CC := /opt/homebrew/opt/llvm/bin/clang

SHIM_DIR   := ../../../../shared/wasm_shim
MONO_DIR   := ../../../../vendor/monocypher/src
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(MONO_DIR) -I$(MONO_DIR)/optional -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

VENDOR_CFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -w

LDFLAGS := --target=wasm32 -O3 -flto -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -nostdlib \
	-Wl,--no-entry -Wl,--export=benchmark -Wl,--gc-sections -Wl,--strip-all -Wl,--lto-O3

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/monocypher.o \
	obj/monocypher-ed25519.o \
	obj/hkdf_sha256.o \
	obj/record_layer.o \
	obj/extensions.o \
	obj/handshake.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/monocypher-ed25519.o: $(MONO_DIR)/optional/monocypher-ed25519.c | obj
	$(CC) $(VENDOR_CFLAGS) -c $< -o $@

obj/hkdf_sha256.o: src/hkdf_sha256.c src/hkdf_sha256.h src/tls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/record_layer.o: src/record_layer.c src/record_layer.h src/hkdf_sha256.h src/tls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/extensions.o: src/extensions.c src/extensions.h src/tls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/handshake.o: src/handshake.c src/handshake.h src/extensions.h src/record_layer.h src/hkdf_sha256.h src/tls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/handshake.h src/record_layer.h src/extensions.h src/hkdf_sha256.h src/tls_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(CC) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
