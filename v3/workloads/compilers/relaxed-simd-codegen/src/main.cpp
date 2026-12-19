#include "loop_ir.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static void init_buffers(rsimd::Buffers &b) {
    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    for (uint32_t i = 0; i < 256; i++) {
        /* Exact dyadic rationals in [-16, 16] so FMA vs unfused mul+add has 0 rounding difference */
        int32_t qa = (int32_t)(glorp_splitmix64(&rng) % 65) - 32;
        int32_t qb = (int32_t)(glorp_splitmix64(&rng) % 33) - 16;
        int32_t qc = (int32_t)(glorp_splitmix64(&rng) % 129) - 64;
        b.f_a[i] = (float)qa * 0.5f;
        b.f_b[i] = (float)qb * 0.25f;
        b.f_c[i] = (float)qc * 0.5f;
        b.i_a[i] = (int32_t)(glorp_splitmix64(&rng) % 4096) - 2048;
        b.i_b[i] = (int32_t)(glorp_splitmix64(&rng) % 4096) - 2048;
        b.f_out_scalar[i] = 0.0f;
        b.f_out_vec[i] = 0.0f;
        b.i_out_scalar[i] = 0;
        b.i_out_vec[i] = 0;
    }
    for (uint32_t i = 0; i < 1024; i++) {
        b.b_a[i] = (int8_t)((int32_t)(glorp_splitmix64(&rng) % 200) - 100);
        /* Keep b_b in [0, 127] (signed 7-bit) for deterministic i32x4.relaxed_dot_i8x16_i7x16_add */
        b.b_b[i] = (int8_t)(glorp_splitmix64(&rng) % 127);
    }
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    rsimd::LoopKernel *kernels = (rsimd::LoopKernel *)glorp_malloc(8 * sizeof(rsimd::LoopKernel));
    rsimd::Buffers *bufs = (rsimd::Buffers *)glorp_malloc(sizeof(rsimd::Buffers));
    uint8_t *wasm_code = (uint8_t *)glorp_malloc(4096);

    uint32_t kcount = 0;
    rsimd::build_loop_kernels(kernels, kcount);

    uint64_t acc = 0xcbf29ce484222325ULL;
    uint32_t eq_ok = 0;

    for (uint32_t ki = 0; ki < kcount; ki++) {
        init_buffers(*bufs);
        rsimd::auto_vectorize_kernel(kernels[ki]);
        uint32_t clen = rsimd::emit_wasm_relaxed_bytes(kernels[ki], wasm_code, 4096);

        rsimd::execute_scalar_kernel(kernels[ki], *bufs);
        rsimd::execute_vector_kernel_musttail(kernels[ki], *bufs);

        /* Verify exact scalar == relaxed-simd equivalence + bulk-memory snapshot copy */
        bool match = true;
        for (uint32_t i = 0; i < kernels[ki].trip_count; i++) {
            if (bufs->f_out_scalar[i] != bufs->f_out_vec[i]) match = false;
            if (bufs->i_out_scalar[i] != bufs->i_out_vec[i]) match = false;
        }
        if (match) eq_ok++;

        /* Bulk-memory copy of output snapshot into f_c/i_b before hashing */
        memcpy(bufs->f_c, bufs->f_out_vec, sizeof(bufs->f_out_vec));
        memcpy(bufs->i_b, bufs->i_out_vec, sizeof(bufs->i_out_vec));

        acc = XXH64(wasm_code, clen, acc ^ kernels[ki].tag);
        acc = XXH64(bufs->f_c, sizeof(bufs->f_c), acc);
        acc = XXH64(bufs->i_b, sizeof(bufs->i_b), acc);
        acc = glorp_fnv1a64_u64(acc, kernels[ki].fma_fused | (kernels[ki].dot_lowered << 8) |
                                     (kernels[ki].select_lowered << 16) | (kernels[ki].trunc_lowered << 24));
    }

    acc = glorp_fnv1a64_u64(acc, eq_ok);
    return acc;
}
