CXX := /opt/homebrew/opt/llvm/bin/clang++
CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft
XXH_DIR := ../../../../vendor/xxHash

COMMON := --target=wasm64 -O3 -flto -msimd128 -mrelaxed-simd -mtail-call -mextended-const \
	-mbulk-memory -msign-ext -mnontrapping-fptoint -mmultivalue -mreference-types \
	-fno-builtin -nostdlib -DNDEBUG \
	-DGLORP_HEAP_BYTES=8388608ULL -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR) -I$(XXH_DIR)

CXXFLAGS := $(COMMON) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS := $(COMMON) -std=c11

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/kiss_fft.o obj/kiss_fftnd.o obj/xxhash.o \
        obj/scene.o obj/hog_features.o obj/fft2d.o obj/kcf_tracker.o obj/main.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/kiss_fft.o: $(KISSFFT_DIR)/kiss_fft.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/kiss_fftnd.o: $(KISSFFT_DIR)/kiss_fftnd.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -Dstderr=0 '-Dfprintf(...)=((void)0)' -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/scene.o: src/scene.cpp src/kcf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/hog_features.o: src/hog_features.cpp src/kcf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/fft2d.o: src/fft2d.cpp src/kcf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/kcf_tracker.o: src/kcf_tracker.cpp src/kcf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/kcf.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) -mwasm64 --no-entry --export=benchmark --gc-sections --strip-all $(OBJS) -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
