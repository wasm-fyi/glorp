#pragma once
#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

namespace tinyml_vm {

static constexpr uint32_t MAX_TENSORS = 48;
static constexpr uint32_t MAX_INSTS   = 64;
static constexpr uint32_t ARENA_BYTES = 262144;
static constexpr uint32_t BIAS_WORDS  = 4096;

enum class TensorOp : uint8_t {
    CONV2D_INT8   = 0,
    DWCONV2D_INT8 = 1,
    MATMUL_INT8   = 2,
    ADD_INT8      = 3,
    RELU6_INT8    = 4,
    AVGPOOL_INT8  = 5,
    SOFTMAX_INT8  = 6,
    HALT          = 7,
};

struct TensorDesc {
    int32_t n;
    int32_t h;
    int32_t w;
    int32_t c;
    uint32_t arena_off;
    int32_t zero_pt;
    float scale;
    int32_t q6_limit; // quantized value for 6.0f
    uint32_t byte_size() const {
        return static_cast<uint32_t>(n * h * w * c);
    }
};

struct TensorInst {
    TensorOp op;
    uint8_t dst;
    uint8_t src0;
    uint8_t src1;      // weights or second tensor
    uint16_t bias_off; // offset into int32 bias_arena (0xFFFF = none)
    uint8_t pad;
    uint8_t stride;
    uint8_t fuse_relu6;
};

struct TensorVM {
    int8_t* arena;
    int32_t* bias_arena;
    TensorDesc tensors[MAX_TENSORS];
    uint32_t num_tensors;
    uint32_t arena_used;
    uint32_t bias_used;
    uint64_t mac_ops;

    void init();
    uint8_t alloc_tensor(int32_t n, int32_t h, int32_t w, int32_t c, float scale, int32_t zp);
    uint16_t alloc_bias(int32_t count);
    int8_t* ptr(uint8_t tid) { return arena + tensors[tid].arena_off; }
    const int8_t* ptr(uint8_t tid) const { return arena + tensors[tid].arena_off; }
    void run(const TensorInst* prog, uint32_t len);
};

// SIMD128 quantized microkernels
void conv2d_int8_simd(TensorVM& vm, const TensorInst& inst);
void dwconv2d_int8_simd(TensorVM& vm, const TensorInst& inst);
void matmul_int8_simd(TensorVM& vm, const TensorInst& inst);
void add_int8_simd(TensorVM& vm, const TensorInst& inst);
void relu6_int8_simd(TensorVM& vm, const TensorInst& inst);
void avgpool_int8_simd(TensorVM& vm, const TensorInst& inst);
void softmax_int8_simd(TensorVM& vm, const TensorInst& inst);

// Scalar reference matmul for differential verification
void matmul_int8_scalar(
    const int8_t* a, const int8_t* b, const int32_t* bias, int8_t* out,
    int32_t M, int32_t K, int32_t N,
    int32_t a_zp, int32_t b_zp, int32_t out_zp,
    float eff_scale, int32_t clamp_lo, int32_t clamp_hi
);

// Model builders/runners
uint64_t run_tinyml_workloads(TensorVM& vm);

} // namespace tinyml_vm
