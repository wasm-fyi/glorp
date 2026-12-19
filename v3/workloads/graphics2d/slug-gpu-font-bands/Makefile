CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
XXH_DIR  := ../../../../vendor/xxHash
QOI_DIR  := ../../../../vendor/qoi

CFLAGS := --target=wasm32 -O2 -msimd128 -mrelaxed-simd -mbulk-memory \
          -msign-ext -mnontrapping-fptoint -mextended-const -mtail-call \
          -mmultivalue -mreference-types -fno-builtin -nostdlib -std=c11 \
          -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXH_DIR) -I$(QOI_DIR)

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all -z stack-size=262144

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/xxhash.o \
        obj/glyph_data.o obj/band_index.o obj/slug_eval.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glyph_data.o: src/glyph_data.c src/slug.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/band_index.o: src/band_index.c src/slug.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/slug_eval.o: src/slug_eval.c src/slug.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/slug.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj
	wasm-tools validate --features=wasm3 $(TARGET)

clean:
	rm -rf obj $(TARGET)
