ODIN := odin
WASM_OPT := wasm-opt
FLAGS := -target:freestanding_wasm32 -microarch:mvp -o:speed -no-bounds-check -disable-assert -no-entry-point
TARGET := out.wasm

SRCS := \
	src/common.odin \
	src/cdcl_sat.odin \
	src/simplex_lp.odin \
	src/mip_bnb.odin \
	src/hungarian.odin \
	src/dlx.odin \
	src/main.odin

.PHONY: all clean

all: $(TARGET)

$(TARGET): $(SRCS)
	$(ODIN) build src $(FLAGS) -out:$(TARGET)
	$(WASM_OPT) --mvp-features \
		--disable-sign-ext \
		--disable-bulk-memory \
		--disable-nontrapping-float-to-int \
		--disable-mutable-globals \
		--disable-multivalue \
		--disable-simd \
		--disable-reference-types \
		-O3 $(TARGET) -o $(TARGET)
	wasm-tools validate --features=wasm1 $(TARGET)

clean:
	rm -f $(TARGET)
