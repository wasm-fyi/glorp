CC := /opt/homebrew/opt/llvm/bin/clang
CFLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -Os -mcpu=mvp -fno-builtin -nostdlib -Wall -Wextra -Werror
LDFLAGS := -Wl,--no-entry -Wl,--export=benchmark -Wl,--strip-all

SRCS := src/main.c src/pic16f84.c src/prog.c
OBJS := main.o pic16f84.o prog.o
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

main.o: src/main.c src/pic16f84.h
	$(CC) $(CFLAGS) -c src/main.c -o main.o

pic16f84.o: src/pic16f84.c src/pic16f84.h
	$(CC) $(CFLAGS) -c src/pic16f84.c -o pic16f84.o

prog.o: src/prog.c src/pic16f84.h
	$(CC) $(CFLAGS) -c src/prog.c -o prog.o

$(TARGET): $(OBJS)
	$(CC) --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -mcpu=mvp -nostdlib $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -f $(OBJS)

clean:
	rm -f $(TARGET) $(OBJS)
