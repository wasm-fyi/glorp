NIM := nim
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
SHIM_DIR := ../../../../shared/wasm_shim
NIM_LIB := $(shell nim dump 2>&1 | grep '/lib$$' | head -n1)
CFLAGS := --target=wasm64 -Oz -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib -DGLORP_HEAP_BYTES=65536 -I"$(NIM_LIB)" -I$(SHIM_DIR) -I$(SHIM_DIR)/include
LDFLAGS := --no-entry --export=benchmark --strip-all

SRCS := src/main.nim src/f8_cpu.nim src/f8_romc.nim src/programs.nim src/panicoverride.nim
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(NIM) c --cpu:wasm64 --os:standalone --threads:off --mm:arc -d:useMalloc --opt:size --noMain --compileOnly --nimcache:.nimcache -d:release src/main.nim
	mkdir -p .nimcache/obj
	for f in .nimcache/*.c; do $(CC) $(CFLAGS) -c "$$f" -o ".nimcache/obj/$$(basename "$$f" .c).o"; done
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o .nimcache/obj/glorp_shim.o
	$(LD) -mwasm64 $(LDFLAGS) .nimcache/obj/*.o -o $(TARGET)
	rm -rf .nimcache

clean:
	rm -rf .nimcache $(TARGET)
