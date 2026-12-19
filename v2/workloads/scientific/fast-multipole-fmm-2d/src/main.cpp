#include "complex_simd.hpp"
#include "quadtree.hpp"
#include "fmm_kernels.hpp"
#include "distributions.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

namespace {

struct ScenarioConfig {
    fmm::DistributionKind kind;
    int32_t num_particles;
    int32_t leaf_cap;
    uint64_t seed;
};

static uint64_t run_scenario(const ScenarioConfig &cfg, const fmm::FmmTables &tables, uint64_t digest_seed) {
    int32_t n = cfg.num_particles;
    auto *particles = static_cast<fmm::Particle *>(glorp_malloc(static_cast<size_t>(n) * sizeof(fmm::Particle)));
    auto *fields    = static_cast<fmm::PotentialField *>(glorp_malloc(static_cast<size_t>(n) * sizeof(fmm::PotentialField)));
    auto *ordered   = static_cast<fmm::PotentialField *>(glorp_malloc(static_cast<size_t>(n) * sizeof(fmm::PotentialField)));

    fmm::generate_distribution(particles, n, cfg.kind, cfg.seed);

    fmm::QuadTree tree;
    tree.build(particles, n, cfg.leaf_cap, 11);
    tree.build_interaction_lists();

    fmm::fmm_solve(tree, particles, n, tables, fields);

    // Verify FMM accuracy against exact O(N^2) direct summation on 32 strided sample particles
    static constexpr int32_t NUM_SAMPLES = 32;
    int32_t sample_idx[NUM_SAMPLES];
    fmm::PotentialField exact[NUM_SAMPLES];
    int32_t stride = n / NUM_SAMPLES;
    for (int32_t s = 0; s < NUM_SAMPLES; ++s) {
        sample_idx[s] = (s * stride + 7) % n;
    }
    fmm::fmm_direct_subset(particles, n, sample_idx, NUM_SAMPLES, exact);

    double err_phi_sq = 0.0, ref_phi_sq = 0.0;
    double err_f_sq = 0.0, ref_f_sq = 0.0;
    for (int32_t s = 0; s < NUM_SAMPLES; ++s) {
        int32_t idx = sample_idx[s];
        double dp = fields[idx].phi - exact[s].phi;
        double dfx = fields[idx].fx - exact[s].fx;
        double dfy = fields[idx].fy - exact[s].fy;
        err_phi_sq += dp * dp;
        ref_phi_sq += exact[s].phi * exact[s].phi;
        err_f_sq   += dfx * dfx + dfy * dfy;
        ref_f_sq   += exact[s].fx * exact[s].fx + exact[s].fy * exact[s].fy;
    }
    double rel_phi_err = sqrt(err_phi_sq / (ref_phi_sq + 1e-30));
    double rel_f_err   = sqrt(err_f_sq / (ref_f_sq + 1e-30));

    // Self-check: FMM order P=16 must achieve < 1e-6 relative L2 error on both potential and force!
    if (!(rel_phi_err < 1e-6) || !(rel_f_err < 1e-6)) {
        return 0xDEAD000000000000ULL
             | (static_cast<uint64_t>(cfg.kind) << 32)
             | static_cast<uint64_t>(rel_phi_err * 1e9);
    }

    // Reorder outputs back to original particle index & compute global electrostatic invariants
    double total_energy = 0.0;
    double force_sum_x = 0.0;
    double force_sum_y = 0.0;
    double force_abs_sum = 0.0;
    for (int32_t i = 0; i < n; ++i) {
        uint32_t orig = particles[i].orig_idx;
        ordered[orig] = fields[i];
        total_energy  += 0.5 * particles[i].q * fields[i].phi;
        double qfx = particles[i].q * fields[i].fx;
        double qfy = particles[i].q * fields[i].fy;
        force_sum_x   += qfx;
        force_sum_y   += qfy;
        force_abs_sum += fabs(qfx) + fabs(qfy);
    }

    // Relative Newton's 3rd law momentum conservation check: |sum q_i F_i| / sum |q_i F_i| < 1e-5
    if (fabs(force_sum_x) > 1e-5 * (force_abs_sum + 1.0) ||
        fabs(force_sum_y) > 1e-5 * (force_abs_sum + 1.0)) {
        return 0xDEAD100000000000ULL | static_cast<uint64_t>(cfg.kind);
    }

    // Quantize potentials and forces into deterministic fixed-point int64 array and hash via XXH64
    auto *quant = static_cast<int64_t *>(glorp_malloc(static_cast<size_t>(n * 3 + 8) * sizeof(int64_t)));
    for (int32_t i = 0; i < n; ++i) {
        quant[i * 3 + 0] = static_cast<int64_t>(floor(ordered[i].phi * 1e6 + 0.5));
        quant[i * 3 + 1] = static_cast<int64_t>(floor(ordered[i].fx  * 1e5 + 0.5));
        quant[i * 3 + 2] = static_cast<int64_t>(floor(ordered[i].fy  * 1e5 + 0.5));
    }
    quant[n * 3 + 0] = static_cast<int64_t>(floor(total_energy * 1e6 + 0.5));
    quant[n * 3 + 1] = tree.num_nodes;
    quant[n * 3 + 2] = tree.num_leaves;
    quant[n * 3 + 3] = tree.max_level;
    quant[n * 3 + 4] = tree.total_list1;
    quant[n * 3 + 5] = tree.total_list2;
    quant[n * 3 + 6] = tree.total_list3;
    quant[n * 3 + 7] = tree.total_list4;

    return XXH64(quant, static_cast<size_t>(n * 3 + 8) * sizeof(int64_t), digest_seed);
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    fmm::FmmTables tables;
    tables.init();

    static constexpr ScenarioConfig scenarios[3] = {
        {fmm::DistributionKind::ClusteredGalaxies, 1280, 24, 0x243F6A8885A308D3ULL},
        {fmm::DistributionKind::VortexRingDipole,  1024, 20, 0x13198A2E03707344ULL},
        {fmm::DistributionKind::PinchedPlasmaGrid, 1024, 24, 0xA4093822299F31D0ULL},
    };

    uint64_t acc = glorp_fnv1a64_init();
    for (int s = 0; s < 3; ++s) {
        glorp_heap_reset();
        uint64_t h = run_scenario(scenarios[s], tables, 0x9E3779B97F4A7C15ULL ^ static_cast<uint64_t>(s + 1));
        if ((h >> 48) == 0xDEADULL) {
            return h;
        }
        acc = glorp_fnv1a64_u64(acc, h);
    }
    return acc;
}
