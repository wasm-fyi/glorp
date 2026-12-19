#include "upres_types.hpp"
#include "xxhash.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }

namespace upres {

static inline uint32_t q_f32(float v, float scale) {
    float s = v * scale;
    if (s > 1e8f) s = 1e8f;
    if (s < -1e8f) s = -1e8f;
    int32_t iv = static_cast<int32_t>(s);
    return static_cast<uint32_t>(iv);
}

static uint64_t run_wavelet_curl_upres() {
    CoarseGrid cg{};
    FineGrid fg{};
    cg.allocate();
    fg.allocate();

    cg.init_plume();
    fg.init_from_coarse(cg);

    const float dt = 0.085f;
    const int num_steps = 6;
    double total_accum = 0.0;

    for (int s = 0; s < num_steps; s++) {
        cg.step(dt, s);
        fg.compute_wavelet_and_curl(cg, static_cast<float>(s + 1) * dt);
        fg.advect_fine_density(cg, dt);
        total_accum += static_cast<double>(
            upres_clamp_energy_accum(fg.dens, cg.band_energy, FNX, FNY, FNZ, CNX, CNY, CNZ)
        );
    }

    // Quantize fine smoke density, turbulent curl velocity, and coarse band energy
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, q_f32(static_cast<float>(total_accum), 100.0f));

    uint32_t* qbuf = static_cast<uint32_t*>(glorp_malloc(sizeof(uint32_t) * 256));
    int qi = 0;
    for (int i = 0; i < FCELLS; i += 37) {
        qbuf[qi++] = q_f32(fg.dens[i], 10000.0f);
        qbuf[qi++] = q_f32(fg.turb_u[i], 10000.0f);
        qbuf[qi++] = q_f32(fg.turb_v[i], 10000.0f);
        qbuf[qi++] = q_f32(fg.turb_w[i], 10000.0f);
        if (qi >= 252) {
            h ^= XXH64(qbuf, static_cast<size_t>(qi) * sizeof(uint32_t), 0x9e3779b97f4a7c15ULL);
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(qi));
            qi = 0;
        }
    }
    if (qi > 0) {
        h ^= XXH64(qbuf, static_cast<size_t>(qi) * sizeof(uint32_t), 0x9e3779b97f4a7c15ULL);
    }

    for (int i = 0; i < CCELLS; i += 13) {
        h = glorp_fnv1a64_u64(h, q_f32(cg.band_energy[i], 100000.0f));
    }
    return h;
}

} // namespace upres

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    return upres::run_wavelet_curl_upres();
}
