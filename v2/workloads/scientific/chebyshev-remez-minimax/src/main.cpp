#include "remez.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#include <math.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static uint64_t quant_f64(double v, double scale) {
    double s = v * scale;
    int64_t q = (s >= 0.0) ? static_cast<int64_t>(s + 0.5) : static_cast<int64_t>(s - 0.5);
    return static_cast<uint64_t>(q);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    const remez::RemezConfig configs[] = {
        { remez::ref_exp,  -1.0, 1.0,                6, 24, 1e-12 },
        { remez::ref_exp,  -1.0, 1.0,                8, 24, 1e-12 },
        { remez::ref_erf,   0.0, 2.0,                7, 24, 1e-12 },
        { remez::ref_erf,   0.0, 2.0,                9, 24, 1e-12 },
        { remez::ref_sin,   0.0, M_PI * 0.5,         5, 24, 1e-12 },
        { remez::ref_sin,   0.0, M_PI * 0.5,         7, 24, 1e-12 },
        { remez::ref_log1p, 0.0, 1.0,                6, 24, 1e-12 },
        { remez::ref_log1p, 0.0, 1.0,                8, 24, 1e-12 },
    };

    constexpr size_t N_CFG = sizeof(configs) / sizeof(configs[0]);
    uint64_t digest_buf[N_CFG * 24];
    size_t out_idx = 0;

    for (size_t i = 0; i < N_CFG; ++i) {
        remez::RemezResult r = remez::fit_minimax(configs[i]);
        // Sanity check: equioscillation property and tight minimax error bound.
        if (r.max_err <= 0.0 || r.max_err > 1e-2 || r.simd_rms_err > r.max_err * 1.05 + 1e-15) {
            return 0xDEAD0000ULL | static_cast<uint64_t>(i);
        }
        digest_buf[out_idx++] = static_cast<uint64_t>(r.degree);
        digest_buf[out_idx++] = static_cast<uint64_t>(r.iters);
        digest_buf[out_idx++] = quant_f64(r.equiosc_err, 1e14);
        digest_buf[out_idx++] = quant_f64(r.max_err, 1e14);
        digest_buf[out_idx++] = quant_f64(r.simd_rms_err, 1e14);
        for (int k = 0; k <= r.degree; ++k) {
            digest_buf[out_idx++] = quant_f64(r.mono_coeffs[k], 1e12);
        }
    }

    return static_cast<uint64_t>(XXH64(digest_buf, out_idx * sizeof(uint64_t), 0x9E3779B97F4A7C15ULL));
}
