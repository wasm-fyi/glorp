ODIN := odin
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-entry-point
TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

$(TARGET): src/main.odin src/mvcc.odin src/ssi.odin src/workload_gen.odin
	$(ODIN) build src $(FLAGS) -out:$(TARGET)

clean:
	rm -f $(TARGET)
