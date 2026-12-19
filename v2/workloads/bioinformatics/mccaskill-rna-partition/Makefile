ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:simd128,bulk-memory,sign-ext,nontrapping-fptoint,multivalue -o:aggressive -no-bounds-check -no-entry-point
TARGET := out.wasm
SRCS := src/energy.odin src/partition.odin src/centroid.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
