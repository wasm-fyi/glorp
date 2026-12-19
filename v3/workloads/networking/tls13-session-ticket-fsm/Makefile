CXX := /opt/homebrew/opt/llvm/bin/clang++
CC  := /opt/homebrew/opt/llvm/bin/clang
LD  := /opt/homebrew/bin/wasm-ld
WASM_TOOLS := wasm-tools
WASM_MERGE := wasm-merge

SHIM_DIR := ../../../../shared/wasm_shim
MONO_DIR := ../../../../vendor/monocypher/src
AES_DIR  := ../../../../vendor/tiny-AES-c
XXH_DIR  := ../../../../vendor/xxHash

COMMON_FLAGS := --target=wasm32 -Os -mtail-call -mbulk-memory -msign-ext \
                -mnontrapping-fptoint -mmultivalue -mreference-types \
                -fno-builtin -nostdlib \
                -Isrc -I$(SHIM_DIR) -I$(SHIM_DIR)/include \
                -I$(MONO_DIR) -I$(AES_DIR) -I$(XXH_DIR) \
                -DXXH_NO_STREAM -DXXH_NO_XXH3 -DXXH_VECTOR=0 '-DXXH_HAS_INCLUDE(x)=0' \
                -DECB=1 -DCBC=0 -DCTR=1 -DAES128=1 \
                -DGLORP_HEAP_BYTES=2097152u

CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
CFLAGS   := $(COMMON_FLAGS) -std=c11 -Wno-unused-parameter -Wno-sign-compare
LDFLAGS  := --no-entry --allow-undefined --export=benchmark \
            --export=tls_cont_client_hello --export=tls_cont_server_hello \
            --export=tls_cont_enc_ext --export=tls_cont_cert_verify \
            --export=tls_cont_finished --export=tls_cont_new_ticket \
            --export=tls_cont_app_data --export-memory \
            --gc-sections --strip-all -z stack-size=131072

OBJS := obj/glorp_shim.o obj/glorp_math_fmt.o obj/monocypher.o obj/aes.o obj/xxhash.o \
        obj/crypto_kdf.o obj/handshake_fsm.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/glorp_math_fmt.o: $(SHIM_DIR)/glorp_math_fmt.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/monocypher.o: $(MONO_DIR)/monocypher.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/aes.o: $(AES_DIR)/aes.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/xxhash.o: $(XXH_DIR)/xxhash.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/crypto_kdf.o: src/crypto_kdf.cpp src/tls13.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/handshake_fsm.o: src/handshake_fsm.cpp src/tls13.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/tls13.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/core.wasm: $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $@

obj/tls_cont_rt.wasm: src/tls_cont_rt.wat | obj
	$(WASM_TOOLS) parse $< -o $@

$(TARGET): obj/core.wasm obj/tls_cont_rt.wasm Makefile
	$(WASM_MERGE) --all-features obj/core.wasm env obj/tls_cont_rt.wasm env -o $@
	rm -rf obj
	$(WASM_TOOLS) validate --features=wasm3 $@

clean:
	rm -rf obj $(TARGET)
