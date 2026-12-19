CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim

DEFINES      := -DGLORP_HEAP_BYTES=2097152u
COMMON_FLAGS := --target=wasm32 -O3 -flto -mcpu=mvp -mno-sign-ext -mno-bulk-memory -mno-nontrapping-fptoint \
	-fno-math-errno -fno-builtin -nostdlib -I$(SHIM_DIR) -I$(SHIM_DIR)/include $(DEFINES)
CXXFLAGS     := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS       := $(COMMON_FLAGS) -std=c11 -Wall -Wextra
LDFLAGS      := --no-entry --export=benchmark --gc-sections --strip-all \
	-mllvm -mattr=-sign-ext,-bulk-memory,-mutable-globals,-nontrapping-fptoint,-reference-types,-multivalue,-simd128

TARGET := out.wasm
OBJS   := glorp_shim.o glorp_math_fmt.o fiber.o channel.o scheduler.o tasks.o main.o

.PHONY: all clean

all: $(TARGET)

glorp_shim.o: $(SHIM_DIR)/glorp_shim.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_shim.c -o $@

glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c $(SHIM_DIR)/glorp_shim.h
	$(CC) $(CFLAGS) -c $(SHIM_DIR)/glorp_math_fmt.c -o $@

fiber.o: src/fiber.cpp src/fiber.hpp
	$(CXX) $(CXXFLAGS) -c src/fiber.cpp -o $@

channel.o: src/channel.cpp src/channel.hpp src/fiber.hpp
	$(CXX) $(CXXFLAGS) -c src/channel.cpp -o $@

scheduler.o: src/scheduler.cpp src/scheduler.hpp src/fiber.hpp src/channel.hpp
	$(CXX) $(CXXFLAGS) -c src/scheduler.cpp -o $@

tasks.o: src/tasks.cpp src/tasks.hpp src/scheduler.hpp src/channel.hpp src/fiber.hpp
	$(CXX) $(CXXFLAGS) -c src/tasks.cpp -o $@

main.o: src/main.cpp src/tasks.hpp src/scheduler.hpp src/channel.hpp src/fiber.hpp
	$(CXX) $(CXXFLAGS) -c src/main.cpp -o $@

$(TARGET): Makefile $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	wasm-opt --mvp-features --disable-sign-ext --disable-bulk-memory --disable-nontrapping-float-to-int --disable-mutable-globals --disable-multivalue --disable-simd --disable-reference-types -O3 $(TARGET) -o $(TARGET)
	rm -f *.o

clean:
	rm -f *.o $(TARGET)
