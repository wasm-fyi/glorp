CC := /opt/homebrew/opt/llvm/bin/clang
LD := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
KISSFFT_DIR := ../../../../vendor/kissfft
XXH_DIR := ../../../../vendor/xxHash

CFLAGS := --target=wasm32 -O3 -fwasm-exceptions -mmultivalue -mreference-types \
	-msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint \
	-fno-builtin -nostdlib -std=c11 -DNDEBUG \
	-DGLORP_HEAP_BYTES=4194304u -DXXH_NO_STREAM '-DXXH_HAS_INCLUDE(x)=0' \
	-Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(KISSFFT_DIR) -I$(XXH_DIR)

C_OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/kiss_fft.o obj/xxhash.o \
          obj/mdct.o obj/lpc_tns.o obj/main.o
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

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -Wno-unused-parameter -c $< -o $@

obj/mdct.o: src/mdct.c src/tns.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/lpc_tns.o: src/lpc_tns.c src/tns.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/main.o: src/main.c src/tns.h | obj
	$(CC) $(CFLAGS) -Wall -Wextra -Werror -c $< -o $@

obj/c_part.wasm: $(C_OBJS)
	$(LD) --no-entry --allow-undefined --export=benchmark \
		--export=tns_kernel_long_fwd --export=tns_kernel_short_fwd \
		--export=tns_kernel_inv_synth --export=tns_checked_levinson_c \
		--export-memory --gc-sections --strip-all $(C_OBJS) -o $@

obj/tns_exn_dispatch.wasm: src/tns_exn_dispatch.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/c_part.wasm obj/tns_exn_dispatch.wasm
	$(WASM_MERGE) --all-features obj/c_part.wasm env obj/tns_exn_dispatch.wasm env -o $@
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
