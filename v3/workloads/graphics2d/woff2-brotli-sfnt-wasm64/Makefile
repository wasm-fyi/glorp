CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
BROTLI_DIR := ../../../../vendor/brotli/c
SHIM_DIR := ../../../../shared/wasm_shim
CFLAGS := --target=wasm64 -O2 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
          -DBROTLI_HAVE_LOG2=0 -DBROTLI_BUILD_32_BIT -DBROTLI_BUILD_LITTLE_ENDIAN \
          -include src/brotli_compat.h \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(BROTLI_DIR)/include

BROTLI_SRCS := $(wildcard $(BROTLI_DIR)/common/*.c) $(wildcard $(BROTLI_DIR)/dec/*.c) $(wildcard $(BROTLI_DIR)/enc/*.c)
APP_SRCS := src/woff2_glyph.c src/woff2_container.c src/main.c
SHIM_SRCS := src/glorp64_shim.c $(SHIM_DIR)/glorp_math_fmt.c
ALL_SRCS := $(APP_SRCS) $(SHIM_SRCS) $(BROTLI_SRCS)
OBJS := $(patsubst %.c,obj/%.o,$(notdir $(ALL_SRCS)))
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/%.o: src/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/%.o: $(SHIM_DIR)/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/%.o: $(BROTLI_DIR)/common/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/%.o: $(BROTLI_DIR)/dec/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/%.o: $(BROTLI_DIR)/enc/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
