CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
WREN_DIR := ../../../../vendor/wren/src

INCLUDES := -Isrc -Isrc/compat -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(WREN_DIR)/include -I$(WREN_DIR)/vm
DEFINES  := -DGLORP_HEAP_BYTES=8388608u -DWREN_OPT_META=0 -DWREN_OPT_RANDOM=0

CFLAGS := --target=wasm32 -O3 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -Xclang -target-abi -Xclang experimental-mv \
	-mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c23 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter -Wno-unused-function

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

SRCS := \
	$(SHIM_DIR)/glorp_shim.c \
	$(SHIM_DIR)/glorp_math_fmt.c \
	$(WREN_DIR)/vm/wren_compiler.c \
	$(WREN_DIR)/vm/wren_core.c \
	$(WREN_DIR)/vm/wren_debug.c \
	$(WREN_DIR)/vm/wren_primitive.c \
	$(WREN_DIR)/vm/wren_utils.c \
	$(WREN_DIR)/vm/wren_value.c \
	$(WREN_DIR)/vm/wren_vm.c \
	src/wren_compat.c \
	src/main.c

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) src/policy.wren
	mkdir -p obj
	for f in $(SRCS); do \
		base=$$(basename $$f .c); \
		$(CC) $(CFLAGS) -c $$f -o obj/$$base.o; \
	done
	$(LD) $(LDFLAGS) obj/*.o -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET) *.o
