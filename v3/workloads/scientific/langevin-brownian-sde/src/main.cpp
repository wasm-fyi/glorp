#include "sde.hpp"
#include "xxhash.h"
#include <math.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

namespace {

constexpr int kNumPaths = 2048;

inline uint64_t mix64(uint64_t h, uint64_t x) {
    uint64_t z = h ^ x;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

inline uint64_t quantize_f64(double v, double scale) {
    if (!isfinite(v)) return 0;
    double s = v * scale;
    return static_cast<uint64_t>(static_cast<int64_t>(s >= 0.0 ? (s + 0.5) : (s - 0.5)));
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    sde_mm_reset();

    auto *milstein_buf = static_cast<double *>(glorp_malloc(sizeof(double) * kNumPaths));
    auto *euler_buf = static_cast<double *>(glorp_malloc(sizeof(double) * kNumPaths));
    auto *langevin_buf = static_cast<double *>(glorp_malloc(sizeof(double) * kNumPaths));

    SdeStats st_heston = run_coupled_heston_milstein(milstein_buf, euler_buf, kNumPaths, 64, 0x53444501ULL);
    SdeStats st_dw = run_langevin_double_well(langevin_buf, kNumPaths, 64, 0x53444502ULL);

    // Store terminal ensembles into Wasm 3.0 secondary memory & reload to verify multi-memory integrity
    sde_mm_store(0, milstein_buf, sizeof(double) * kNumPaths);
    sde_mm_store(1, langevin_buf, sizeof(double) * kNumPaths);
    sde_mm_load(0, euler_buf, sizeof(double) * kNumPaths);

    auto *q_buf = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * kNumPaths * 2));
    for (int i = 0; i < kNumPaths; ++i) {
        double a = euler_buf[i] * 1000.0;
        double b = langevin_buf[i] * 10000.0;
        q_buf[i] = static_cast<int32_t>(a >= 0.0 ? (a + 0.5) : (a - 0.5));
        q_buf[kNumPaths + i] = static_cast<int32_t>(b >= 0.0 ? (b + 0.5) : (b - 0.5));
    }

    uint64_t acc = 0xcbf29ce484222325ULL;
    acc = mix64(acc, quantize_f64(st_heston.mean, 10000.0));
    acc = mix64(acc, quantize_f64(st_heston.variance, 1000.0));
    acc = mix64(acc, quantize_f64(st_heston.skewness, 10000.0));
    acc = mix64(acc, quantize_f64(st_heston.strong_l1_diff, 10000.0));
    acc = mix64(acc, static_cast<uint64_t>(st_heston.crossings));
    acc = mix64(acc, quantize_f64(st_dw.mean, 10000.0));
    acc = mix64(acc, quantize_f64(st_dw.variance, 10000.0));
    acc = mix64(acc, static_cast<uint64_t>(st_dw.crossings));

    uint64_t h_ens = static_cast<uint64_t>(XXH64(q_buf, sizeof(int32_t) * kNumPaths * 2, acc));
    return mix64(acc, h_ens);
}
