CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

XXHASH_DIR := ../../../../vendor/xxHash
SHIM_DIR   := ../../../../shared/wasm_shim

INCLUDES := -Isrc -I$(XXHASH_DIR) -I$(SHIM_DIR) -I$(SHIM_DIR)/include
DEFINES  := -DGLORP_HEAP_BYTES=4194304u

COMMON_FLAGS := --target=wasm64 -O2 -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint -fno-builtin -nostdlib $(INCLUDES) $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -DXXH_STATIC_LINKING_ONLY -std=c++20 -fno-exceptions -fno-rtti
CFLAGS       := $(COMMON_FLAGS)
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): Makefile src/main.cpp src/aries_recovery.cpp src/wal_log.cpp src/page_store.cpp src/wal_types.hpp src/aries_recovery.hpp src/wal_log.hpp src/page_store.hpp src/glorp64_shim.c $(XXHASH_DIR)/xxhash.c
	$(CC) $(CFLAGS) -c src/glorp64_shim.c -o glorp_shim.o
	$(CC) $(CFLAGS) -c $(XXHASH_DIR)/xxhash.c -o xxhash.o
	$(CXX) $(CXXFLAGS) -c src/page_store.cpp -o page_store.o
	$(CXX) $(CXXFLAGS) -c src/wal_log.cpp -o wal_log.o
	$(CXX) $(CXXFLAGS) -c src/aries_recovery.cpp -o aries_recovery.o
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o main.o
	$(LD) -mwasm64 $(LDFLAGS) \
		glorp_shim.o xxhash.o page_store.o wal_log.o aries_recovery.o main.o \
		-o $(TARGET)
	wasm-opt --mvp-features --enable-memory64 --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O2 $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
