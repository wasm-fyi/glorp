#include "grid3d.hpp"
#include "smagorinsky.hpp"
#include "solver3d.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

using namespace les;

static uint64_t verify_kat() {
    LesGrid3D *g = alloc_grid(BcMode::ChannelXZPeriodicWallY);

    // 1. Uniform flow u = 2.0: zero strain rate, zero eddy viscosity
    clear_field_simd(g->u, 2.0f);
    clear_field_simd(g->v, 0.0f);
    clear_field_simd(g->w, 0.0f);
    SgsSummary s0 = update_static_smagorinsky(g, 0.17f);
    if (s0.mean_strain > 1e-5f || s0.max_nu_t > 1e-6f) {
        return 0xDEAD0001ULL;
    }

    // 2. Pure linear shear flow u = gamma * y -> S12 = gamma/2, |S| = sqrt(2 * 2 * (gamma/2)^2) = gamma!
    const float gamma = 3.0f;
    for (int z = 0; z < NZ; z++) {
        for (int y = 0; y < NY; y++) {
            float uy = gamma * float(y) * DX;
            for (int x = 0; x < NX; x++) {
                g->u[idx3(x, y, z)] = uy;
            }
        }
    }
    SgsSummary s1 = update_static_smagorinsky(g, 0.17f);
    float center_sn = g->strain_norm[idx3(NX / 2, NY / 2, NZ / 2)];
    if (fabsf(center_sn - gamma) > 1e-3f) {
        return 0xDEAD0002ULL;
    }
    if (s1.max_nu_t <= 0.0f || s1.sgs_dissipation <= 0.0f) {
        return 0xDEAD0003ULL;
    }

    // 3. Dynamic Germano-Lilly on 3D Taylor-Green vortex: positive bounded Cs
    LesGrid3D *gt = alloc_grid(BcMode::Periodic3D);
    init_taylor_green(gt, 1.5f);
    SgsSummary s2 = update_dynamic_germano_lilly(gt);
    if (s2.mean_cs <= 0.005f || s2.mean_cs > 0.30f || s2.sgs_dissipation <= 0.0f) {
        return 0xDEAD0004ULL;
    }

    return 0ULL;
}

static uint64_t run_les_simulation(BcMode bc, bool dynamic_cs, int steps, float u0, float nu_mol, float dt) {
    LesGrid3D *g = alloc_grid(bc);
    if (bc == BcMode::Periodic3D) {
        init_taylor_green(g, u0);
    } else {
        init_channel_shear(g, u0);
    }

    uint64_t h = glorp_fnv1a64_init();
    FlowMetrics m{};
    for (int step = 0; step < steps; step++) {
        m = step_les_solver(g, nu_mol, dt, dynamic_cs, 0.17f);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int32_t>(m.kinetic_energy * 10000.0f)));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(static_cast<int32_t>(m.sgs.sgs_dissipation * 10000.0f)));
    }

    // Quantize 3D eddy viscosity and velocity fields + exercise sign-extension on regime_tag
    int32_t *q = static_cast<int32_t *>(glorp_malloc(NCELLS * 2 * sizeof(int32_t)));
    for (int i = 0; i < NCELLS; i++) {
        q[i * 2] = static_cast<int32_t>(g->nu_t[i] * 65536.0f);
        q[i * 2 + 1] = static_cast<int32_t>((g->u[i] + g->v[i] - g->w[i]) * 4096.0f);
        // Sign-extend int8_t regime_tag -> int64_t
        int64_t tag = static_cast<int64_t>(g->regime_tag[i]);
        if ((i & 15) == 0) {
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(tag));
        }
    }

    uint64_t xxh = XXH64(q, static_cast<size_t>(NCELLS) * 2 * sizeof(int32_t), h);
    return glorp_fnv1a64_u64(h, xxh);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t err = verify_kat();
    if (err != 0) return err;

    // Reset heap before main simulations to keep arena compact and deterministic
    glorp_heap_reset();

    // Simulation 1: 3D Decaying Taylor-Green Turbulence with Dynamic Germano-Lilly SGS model
    uint64_t h1 = run_les_simulation(BcMode::Periodic3D, true, 12, 1.8f, 0.0005f, 0.025f);

    glorp_heap_reset();
    // Simulation 2: 3D Wall-Bounded Turbulent Channel Shear Layer with Van Driest Smagorinsky-Lilly SGS
    uint64_t h2 = run_les_simulation(BcMode::ChannelXZPeriodicWallY, false, 14, 1.6f, 0.0008f, 0.022f);

    return glorp_fnv1a64_u64(h1, h2);
}
