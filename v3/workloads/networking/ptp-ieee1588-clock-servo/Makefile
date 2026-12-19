CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools

SHIM_DIR := ../../../../shared/wasm_shim

CFLAGS := --target=wasm32 -Oz -std=c11 -msimd128 -mrelaxed-simd -mnontrapping-fptoint \
          -mmultivalue -mbulk-memory -fno-builtin -nostdlib \
          -DGLORP_HEAP_BYTES=262144u \
          -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include

OBJS := obj/glorp_shim.o obj/bmca.o obj/servo.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/bmca.o: src/bmca.c src/ptp.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/servo.o: src/servo.c src/ptp.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/ptp.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

$(TARGET): $(OBJS) Makefile
	$(LD) --no-entry --export=benchmark --export-memory --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
