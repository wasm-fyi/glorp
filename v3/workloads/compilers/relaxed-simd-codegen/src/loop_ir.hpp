#ifndef LOOP_IR_HPP
#define LOOP_IR_HPP

#include <stdint.h>
#include <stddef.h>

namespace rsimd {

enum ScalarOp : uint8_t {
    S_LOAD_F32 = 0,
    S_LOAD_I32 = 1,
    S_LOAD_I8  = 2,
    S_FMUL     = 3,
    S_FADD     = 4,
    S_FSUB     = 5,
    S_CMP_GT_I32 = 6,
    S_SELECT_I32 = 7,
    S_F2I_SAT  = 8,
    S_DOT4_I8_I7_ADD = 9,
    S_STORE_F32 = 10,
    S_STORE_I32 = 11,
};

struct ScalarInsn {
    uint16_t id;
    ScalarOp op;
    uint8_t buf_idx;
    uint16_t lhs;
    uint16_t rhs;
    uint16_t aux;
    bool dead;
};

enum VecOp : uint8_t {
    V_LOAD_128 = 0,
    V_RELAXED_MADD_F32 = 1,
    V_RELAXED_NMADD_F32 = 2,
    V_RELAXED_LANESELECT_I32 = 3,
    V_RELAXED_TRUNC_F32_S = 4,
    V_RELAXED_DOT_I8_I7_ADD = 5,
    V_CMP_GT_I32 = 6,
    V_FMUL_F32 = 7,
    V_FADD_F32 = 8,
    V_FSUB_F32 = 9,
    V_STORE_128 = 10,
    V_END = 11,
};

struct VecInsn {
    VecOp op;
    uint8_t dst_reg;
    uint8_t src0;
    uint8_t src1;
    uint8_t src2;
    uint8_t buf_idx;
};

struct LoopKernel {
    uint32_t tag;
    uint32_t trip_count; // multiple of 4 (or 16 for i8 dot)
    uint32_t lane_width; // 4 or 16
    ScalarInsn scalar[64];
    uint32_t scalar_count;
    VecInsn vec[64];
    uint32_t vec_count;
    uint32_t fma_fused;
    uint32_t select_lowered;
    uint32_t dot_lowered;
    uint32_t trunc_lowered;
};

struct alignas(16) Buffers {
    float f_a[256];
    float f_b[256];
    float f_c[256];
    float f_out_scalar[256];
    float f_out_vec[256];
    int32_t i_a[256];
    int32_t i_b[256];
    int32_t i_out_scalar[256];
    int32_t i_out_vec[256];
    int8_t b_a[1024];
    int8_t b_b[1024];
};

void build_loop_kernels(LoopKernel *out_kernels, uint32_t &out_count);
void auto_vectorize_kernel(LoopKernel &k);
uint32_t emit_wasm_relaxed_bytes(const LoopKernel &k, uint8_t *out, uint32_t cap);
void execute_scalar_kernel(const LoopKernel &k, Buffers &bufs);
void execute_vector_kernel_musttail(const LoopKernel &k, Buffers &bufs);

} // namespace rsimd

#endif
