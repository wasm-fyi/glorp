ODIN := odin
FLAGS := -target:freestanding_wasm32 -target-features:bulk-memory,sign-ext,nontrapping-fptoint,reference-types -o:size -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm
SRCS := src/predictor.odin src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS) Makefile
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
