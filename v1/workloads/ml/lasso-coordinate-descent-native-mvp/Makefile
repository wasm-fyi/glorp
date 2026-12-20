ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-entry-point
TARGET := out.wasm
SRCS := src/dataset.odin src/lasso.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
