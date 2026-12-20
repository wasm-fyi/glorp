#include "tensor_vm.hpp"
#include "xxhash.h"

namespace tinyml_vm {

static void fill_quant_weights(int8_t* dst, uint32_t len, uint64_t* rng, int32_t range) {
    for (uint32_t i = 0; i < len; ++i) {
        uint64_t r = glorp_splitmix64(rng);
        int32_t v = static_cast<int32_t>(r % static_cast<uint64_t>(2 * range + 1)) - range;
        dst[i] = static_cast<int8_t>(v);
    }
}

static void fill_bias(int32_t* dst, uint32_t len, uint64_t* rng) {
    for (uint32_t i = 0; i < len; ++i) {
        uint64_t r = glorp_splitmix64(rng);
        dst[i] = static_cast<int32_t>(r % 401ULL) - 200;
    }
}

uint64_t run_tinyml_workloads(TensorVM& vm) {
    uint64_t rng = 0x243f6a8885a308d3ULL;
    uint64_t h = glorp_fnv1a64_init();

    // --- Graph 1: MobileNet-micro Quantized Vision/Audio Classifier ---
    // Input: 1x16x16x16 int8
    uint8_t t_in   = vm.alloc_tensor(1, 16, 16, 16, 0.025f, -10);
    uint8_t w_c1   = vm.alloc_tensor(16, 3, 3, 16, 0.015f, 0);
    uint16_t b_c1  = vm.alloc_bias(16);
    uint8_t t_c1   = vm.alloc_tensor(1, 8, 8, 16, 0.040f, -128);

    uint8_t w_dw   = vm.alloc_tensor(1, 3, 3, 16, 0.020f, 0);
    uint16_t b_dw  = vm.alloc_bias(16);
    uint8_t t_dw   = vm.alloc_tensor(1, 8, 8, 16, 0.045f, -128);

    uint8_t w_pw   = vm.alloc_tensor(32, 1, 1, 16, 0.018f, 0);
    uint16_t b_pw  = vm.alloc_bias(32);
    uint8_t t_pw   = vm.alloc_tensor(1, 8, 8, 32, 0.050f, -128);

    uint8_t t_pool = vm.alloc_tensor(1, 1, 1, 32, 0.050f, -128);

    uint8_t w_fc1  = vm.alloc_tensor(16, 1, 1, 32, 0.022f, 0);
    uint16_t b_fc1 = vm.alloc_bias(16);
    uint8_t t_fc1  = vm.alloc_tensor(1, 1, 1, 16, 0.080f, 0);
    uint8_t t_prob = vm.alloc_tensor(1, 1, 1, 16, 1.0f / 255.0f, -128);

    fill_quant_weights(vm.ptr(w_c1), vm.tensors[w_c1].byte_size(), &rng, 48);
    fill_quant_weights(vm.ptr(w_dw), vm.tensors[w_dw].byte_size(), &rng, 42);
    fill_quant_weights(vm.ptr(w_pw), vm.tensors[w_pw].byte_size(), &rng, 52);
    fill_quant_weights(vm.ptr(w_fc1), vm.tensors[w_fc1].byte_size(), &rng, 45);
    fill_bias(vm.bias_arena + b_c1, 16, &rng);
    fill_bias(vm.bias_arena + b_dw, 16, &rng);
    fill_bias(vm.bias_arena + b_pw, 32, &rng);
    fill_bias(vm.bias_arena + b_fc1, 16, &rng);

    const TensorInst mobilenet_prog[] = {
        {TensorOp::CONV2D_INT8,   t_c1,   t_in,   w_c1,  b_c1,  1, 2, 1},
        {TensorOp::DWCONV2D_INT8, t_dw,   t_c1,   w_dw,  b_dw,  1, 1, 1},
        {TensorOp::CONV2D_INT8,   t_pw,   t_dw,   w_pw,  b_pw,  0, 1, 1},
        {TensorOp::AVGPOOL_INT8,  t_pool, t_pw,   0,     0xFFFF,0, 1, 0},
        {TensorOp::MATMUL_INT8,   t_fc1,  t_pool, w_fc1, b_fc1, 0, 1, 0},
        {TensorOp::SOFTMAX_INT8,  t_prob, t_fc1,  0,     0xFFFF,0, 1, 0},
        {TensorOp::HALT,          0,      0,      0,     0xFFFF,0, 0, 0},
    };

    // --- Graph 2: Residual Quantized Sensor-Fusion MLP ---
    uint8_t r_in   = vm.alloc_tensor(8, 1, 1, 32, 0.030f, 0);
    uint8_t w_r1   = vm.alloc_tensor(32, 1, 1, 32, 0.020f, 0);
    uint16_t b_r1  = vm.alloc_bias(32);
    uint8_t r_h1   = vm.alloc_tensor(8, 1, 1, 32, 0.040f, -128);
    uint8_t w_r2   = vm.alloc_tensor(32, 1, 1, 32, 0.020f, 0);
    uint16_t b_r2  = vm.alloc_bias(32);
    uint8_t r_h2   = vm.alloc_tensor(8, 1, 1, 32, 0.040f, 0);
    uint8_t r_add  = vm.alloc_tensor(8, 1, 1, 32, 0.045f, 0);
    uint8_t r_act  = vm.alloc_tensor(8, 1, 1, 32, 0.045f, -128);
    uint8_t w_r3   = vm.alloc_tensor(16, 1, 1, 32, 0.025f, 0);
    uint16_t b_r3  = vm.alloc_bias(16);
    uint8_t r_out  = vm.alloc_tensor(8, 1, 1, 16, 0.075f, 0);

    fill_quant_weights(vm.ptr(w_r1), vm.tensors[w_r1].byte_size(), &rng, 40);
    fill_quant_weights(vm.ptr(w_r2), vm.tensors[w_r2].byte_size(), &rng, 40);
    fill_quant_weights(vm.ptr(w_r3), vm.tensors[w_r3].byte_size(), &rng, 48);
    fill_bias(vm.bias_arena + b_r1, 32, &rng);
    fill_bias(vm.bias_arena + b_r2, 32, &rng);
    fill_bias(vm.bias_arena + b_r3, 16, &rng);

    const TensorInst resmlp_prog[] = {
        {TensorOp::MATMUL_INT8, r_h1,  r_in,  w_r1, b_r1,  0, 1, 1},
        {TensorOp::MATMUL_INT8, r_h2,  r_h1,  w_r2, b_r2,  0, 1, 0},
        {TensorOp::ADD_INT8,    r_add, r_in,  r_h2, 0xFFFF,0, 1, 0},
        {TensorOp::RELU6_INT8,  r_act, r_add, 0,    0xFFFF,0, 1, 0},
        {TensorOp::MATMUL_INT8, r_out, r_act, w_r3, b_r3,  0, 1, 0},
        {TensorOp::HALT,        0,     0,     0,    0xFFFF,0, 0, 0},
    };

    // Run 6 inference batches across both neural graphs
    for (int batch = 0; batch < 6; ++batch) {
        fill_quant_weights(vm.ptr(t_in), vm.tensors[t_in].byte_size(), &rng, 60);
        fill_quant_weights(vm.ptr(r_in), vm.tensors[r_in].byte_size(), &rng, 64);

        vm.run(mobilenet_prog, 7);
        vm.run(resmlp_prog, 6);

        // Differential scalar check on t_fc1 matmul on batch 0
        if (batch == 0) {
            int8_t scalar_fc1[16];
            const TensorDesc& A = vm.tensors[t_pool];
            const TensorDesc& B = vm.tensors[w_fc1];
            const TensorDesc& D = vm.tensors[t_fc1];
            matmul_int8_scalar(
                vm.ptr(t_pool), vm.ptr(w_fc1), vm.bias_arena + b_fc1, scalar_fc1,
                1, 32, 16, A.zero_pt, B.zero_pt, D.zero_pt,
                (A.scale * B.scale) / D.scale, -128, 127
            );
            const int8_t* simd_fc1 = vm.ptr(t_fc1);
            for (int i = 0; i < 16; ++i) {
                if (scalar_fc1[i] != simd_fc1[i]) {
                    return 0xDEAD0005ULL;
                }
            }
        }

        h ^= XXH64(vm.ptr(t_prob), vm.tensors[t_prob].byte_size(), static_cast<uint64_t>(batch) + 1ULL);
        h = glorp_fnv1a64_u64(h, XXH64(vm.ptr(r_out), vm.tensors[r_out].byte_size(), static_cast<uint64_t>(batch) + 101ULL));
    }

    h = glorp_fnv1a64_u64(h, vm.mac_ops);
    return h;
}

} // namespace tinyml_vm
