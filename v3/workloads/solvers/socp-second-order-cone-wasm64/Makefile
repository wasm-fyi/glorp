CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR   := ../../../../shared/wasm_shim
XXHASH_DIR := ../../../../vendor/xxHash

INCLUDES := -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(XXHASH_DIR)
DEFINES  := -DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM -DXXH_INLINE_ALL -DXXH_VECTOR=0 -D'XXH_HAS_INCLUDE(x)=0'

CFLAGS := --target=wasm64 -Os -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-mmultivalue -mreference-types -mmutable-globals -fno-builtin -nostdlib \
	-std=c11 $(INCLUDES) $(DEFINES) -Wall -Wextra -Wno-unused-parameter

LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

OBJS := \
	obj/glorp_shim.o \
	obj/glorp_math_fmt.o \
	obj/jordan.o \
	obj/kkt_ldl.o \
	obj/hsd_ipm.o \
	obj/problems.o \
	obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: src/glorp64_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/jordan.o: src/jordan.c src/socp_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/kkt_ldl.o: src/kkt_ldl.c src/socp_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/hsd_ipm.o: src/hsd_ipm.c src/socp_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/problems.o: src/problems.c src/socp_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/main.o: src/main.c src/socp_types.h | obj
	$(CC) $(CFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
