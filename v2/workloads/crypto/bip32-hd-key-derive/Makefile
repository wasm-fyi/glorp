CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
CFLAGS := --target=wasm32 -Oz -mmultivalue -Xclang -target-abi -Xclang experimental-mv \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mreference-types -mmutable-globals \
	-fno-builtin -nostdlib -DGLORP_HEAP_BYTES=65536 \
	-Isrc -I../../../../vendor/monocypher/src -I../../../../vendor/monocypher/src/optional \
	-I../../../../shared/wasm_shim -I../../../../shared/wasm_shim/include

SRCS := src/hash.c src/secp256k1.c src/bip32.c src/main.c \
	../../../../vendor/monocypher/src/monocypher.c \
	../../../../vendor/monocypher/src/optional/monocypher-ed25519.c \
	../../../../shared/wasm_shim/glorp_shim.c \
	../../../../shared/wasm_shim/glorp_math_fmt.c

OBJS := obj/hash.o obj/secp256k1.o obj/bip32.o obj/main.o \
	obj/monocypher.o obj/monocypher-ed25519.o obj/glorp_shim.o obj/glorp_math_fmt.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/hash.o: src/hash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/secp256k1.o: src/secp256k1.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/bip32.o: src/bip32.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/monocypher.o: ../../../../vendor/monocypher/src/monocypher.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/monocypher-ed25519.o: ../../../../vendor/monocypher/src/optional/monocypher-ed25519.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_shim.o: ../../../../shared/wasm_shim/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: ../../../../shared/wasm_shim/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
