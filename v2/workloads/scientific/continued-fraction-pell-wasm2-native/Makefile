CC := /opt/homebrew/opt/llvm/bin/clang
CXX := /opt/homebrew/opt/llvm/bin/clang++
LD := /opt/homebrew/bin/wasm-ld

SHIM_DIR := ../../../../shared/wasm_shim
LTM_DIR := ../../../../vendor/libtommath

COMMON_FLAGS := --target=wasm32 -msimd128 -mbulk-memory -msign-ext -mnontrapping-fptoint -mmutable-globals -mmultivalue -mreference-types -O3 -mcpu=mvp \
	-mno-sign-ext \
	-fno-builtin -nostdlib \
	-DGLORP_HEAP_BYTES=262144 -DMP_NO_FILE -DMP_32BIT -DMP_NO_ZERO_ON_FREE \
	-I$(SHIM_DIR) -I$(SHIM_DIR)/include -I$(LTM_DIR)
CFLAGS := $(COMMON_FLAGS) -std=c11
CXXFLAGS := $(COMMON_FLAGS) -std=c++20 -fno-exceptions -fno-rtti -Wall -Wextra -Werror
LDFLAGS := --no-entry --export=benchmark --gc-sections --strip-all

LTM_SRCS := \
	bn_cutoffs.c \
	bn_mp_abs.c \
	bn_mp_add.c \
	bn_mp_add_d.c \
	bn_mp_clamp.c \
	bn_mp_clear.c \
	bn_mp_clear_multi.c \
	bn_mp_cmp.c \
	bn_mp_cmp_d.c \
	bn_mp_cmp_mag.c \
	bn_mp_copy.c \
	bn_mp_count_bits.c \
	bn_mp_div.c \
	bn_mp_div_2.c \
	bn_mp_div_2d.c \
	bn_mp_div_d.c \
	bn_mp_exch.c \
	bn_mp_get_mag_u64.c \
	bn_mp_grow.c \
	bn_mp_init.c \
	bn_mp_init_copy.c \
	bn_mp_init_multi.c \
	bn_mp_init_size.c \
	bn_mp_lshd.c \
	bn_mp_mod.c \
	bn_mp_mod_2d.c \
	bn_mp_mul.c \
	bn_mp_mul_2.c \
	bn_mp_mul_2d.c \
	bn_mp_mul_d.c \
	bn_mp_neg.c \
	bn_mp_rshd.c \
	bn_mp_set_i64.c \
	bn_mp_set_u64.c \
	bn_mp_sqr.c \
	bn_mp_sub.c \
	bn_mp_sub_d.c \
	bn_mp_zero.c \
	bn_s_mp_add.c \
	bn_s_mp_balance_mul.c \
	bn_s_mp_div_3.c \
	bn_s_mp_karatsuba_mul.c \
	bn_s_mp_karatsuba_sqr.c \
	bn_s_mp_mul_digs.c \
	bn_s_mp_mul_digs_fast.c \
	bn_s_mp_sqr.c \
	bn_s_mp_sqr_fast.c \
	bn_s_mp_sub.c \
	bn_s_mp_toom_mul.c \
	bn_s_mp_toom_sqr.c

LTM_OBJS := $(patsubst %.c,obj/ltm_%.o,$(LTM_SRCS))
OBJS := obj/glorp_shim.o $(LTM_OBJS) obj/pell_solver.o obj/main.o

TARGET := out.wasm

.PHONY: all clean

all: $(TARGET)

obj:
	mkdir -p obj

obj/glorp_shim.o: $(SHIM_DIR)/glorp_shim.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/ltm_%.o: $(LTM_DIR)/%.c | obj
	$(CC) $(CFLAGS) -c $< -o $@

obj/pell_solver.o: src/pell_solver.cpp src/pell_solver.hpp src/mp_wrap.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

obj/main.o: src/main.cpp src/pell_solver.hpp src/mp_wrap.hpp | obj
	$(CXX) $(CXXFLAGS) -c $< -o $@

$(TARGET): $(OBJS)
	$(LD) $(LDFLAGS) $(OBJS) -o $(TARGET)
	rm -rf obj

clean:
	rm -rf obj $(TARGET)
