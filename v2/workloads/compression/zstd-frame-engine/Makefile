CC := /opt/homebrew/opt/llvm@18/bin/clang

SHIM_DIR := ../../../../shared/wasm_shim
ZSTD_DIR := ../../../../vendor/zstd/lib

WASM2_FLAGS := --target=wasm32 -O3 \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals \
	-nostdlib

DEFS := -DGLORP_HEAP_BYTES=33554432u \
	-DZSTD_DISABLE_ASM \
	-DXXH_NAMESPACE=ZSTD_ \
	-DZSTD_LEGACY_SUPPORT=0 \
	-DZSTD_LIB_DEPRECATED=0 \
	-DZSTD_STRIP_ERROR_STRINGS=1 \
	-DNDEBUG

INCLUDES := -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
	-I$(ZSTD_DIR) -I$(ZSTD_DIR)/common -I$(ZSTD_DIR)/compress -I$(ZSTD_DIR)/decompress

CFLAGS := $(WASM2_FLAGS) $(DEFS) $(INCLUDES) -Wno-unused-parameter -Wno-unused-function -Wno-sign-compare
SHIM_CFLAGS := $(WASM2_FLAGS) -fno-builtin $(DEFS) $(INCLUDES) -Wno-unused-parameter
APP_CFLAGS := $(WASM2_FLAGS) $(DEFS) $(INCLUDES) -Wall -Wextra -Werror

LDFLAGS := --target=wasm32 -nostdlib \
	-Wl,--no-entry -Wl,--export-dynamic -Wl,--gc-sections

ZSTD_COMMON_SRCS := \
	$(ZSTD_DIR)/common/debug.c \
	$(ZSTD_DIR)/common/entropy_common.c \
	$(ZSTD_DIR)/common/error_private.c \
	$(ZSTD_DIR)/common/fse_decompress.c \
	$(ZSTD_DIR)/common/pool.c \
	$(ZSTD_DIR)/common/threading.c \
	$(ZSTD_DIR)/common/xxhash.c \
	$(ZSTD_DIR)/common/zstd_common.c

ZSTD_COMPRESS_SRCS := \
	$(ZSTD_DIR)/compress/fse_compress.c \
	$(ZSTD_DIR)/compress/hist.c \
	$(ZSTD_DIR)/compress/huf_compress.c \
	$(ZSTD_DIR)/compress/zstd_compress.c \
	$(ZSTD_DIR)/compress/zstd_compress_literals.c \
	$(ZSTD_DIR)/compress/zstd_compress_sequences.c \
	$(ZSTD_DIR)/compress/zstd_compress_superblock.c \
	$(ZSTD_DIR)/compress/zstd_double_fast.c \
	$(ZSTD_DIR)/compress/zstd_fast.c \
	$(ZSTD_DIR)/compress/zstd_lazy.c \
	$(ZSTD_DIR)/compress/zstd_ldm.c \
	$(ZSTD_DIR)/compress/zstd_opt.c \
	$(ZSTD_DIR)/compress/zstd_preSplit.c \
	$(ZSTD_DIR)/compress/zstdmt_compress.c

ZSTD_DECOMPRESS_SRCS := \
	$(ZSTD_DIR)/decompress/huf_decompress.c \
	$(ZSTD_DIR)/decompress/zstd_ddict.c \
	$(ZSTD_DIR)/decompress/zstd_decompress.c \
	$(ZSTD_DIR)/decompress/zstd_decompress_block.c

APP_SRCS := \
	src/corpus.c \
	src/simd_hash.c \
	src/engine.c \
	src/main.c

ZSTD_COMMON_OBJS := $(patsubst $(ZSTD_DIR)/common/%.c,obj/zc_%.o,$(ZSTD_COMMON_SRCS))
ZSTD_COMPRESS_OBJS := $(patsubst $(ZSTD_DIR)/compress/%.c,obj/zcmp_%.o,$(ZSTD_COMPRESS_SRCS))
ZSTD_DECOMPRESS_OBJS := $(patsubst $(ZSTD_DIR)/decompress/%.c,obj/zdec_%.o,$(ZSTD_DECOMPRESS_SRCS))
SHIM_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o
APP_OBJS := $(patsubst src/%.c,obj/app_%.o,$(APP_SRCS))

ALL_OBJS := $(SHIM_OBJS) $(ZSTD_COMMON_OBJS) $(ZSTD_COMPRESS_OBJS) $(ZSTD_DECOMPRESS_OBJS) $(APP_OBJS)

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(SHIM_CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(SHIM_CFLAGS) -c $< -o $@

obj/zc_%.o: $(ZSTD_DIR)/common/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/zcmp_%.o: $(ZSTD_DIR)/compress/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/zdec_%.o: $(ZSTD_DIR)/decompress/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/app_%.o: src/%.c | obj
	$(CC) $(APP_CFLAGS) -c $< -o $@

$(TARGET): $(ALL_OBJS)
	$(CC) $(LDFLAGS) $(ALL_OBJS) -o $(TARGET)
	wasm-tools validate --features=wasm2 $(TARGET)

clean:
	rm -rf obj $(TARGET)
