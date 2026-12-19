ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:bulk-memory,sign-ext,nontrapping-fptoint,reference-types,multivalue -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/smile_const.odin src/smile_tables.odin src/smile_encoder.odin src/smile_decoder.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET) *.o
