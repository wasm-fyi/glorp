#include "bisect.hpp"
#include "glorp_shim.h"
#include <stdlib.h>

static uint32_t rng_next(uint64_t *s) {
    return static_cast<uint32_t>(glorp_splitmix64(s) >> 16);
}

static Netlist gen_planted_graph(uint64_t seed, uint32_t half_n, uint32_t deg_in, uint32_t bridge_edges) {
    uint32_t n = half_n * 2;
    uint32_t m = n * deg_in / 2 + bridge_edges;
    uint32_t *sizes = static_cast<uint32_t *>(malloc(m * sizeof(uint32_t)));
    uint32_t *pins = static_cast<uint32_t *>(malloc(m * 2 * sizeof(uint32_t)));
    int32_t *weights = static_cast<int32_t *>(malloc(m * sizeof(int32_t)));

    uint32_t ni = 0;
    for (uint32_t side = 0; side < 2; side++) {
        uint32_t base = side * half_n;
        for (uint32_t k = 0; k < half_n * deg_in / 2; k++) {
            uint32_t u = base + (rng_next(&seed) % half_n);
            uint32_t v = base + (rng_next(&seed) % half_n);
            sizes[ni] = 2;
            pins[ni * 2] = u;
            pins[ni * 2 + 1] = v;
            weights[ni] = 1 + static_cast<int32_t>(rng_next(&seed) % 4);
            ni++;
        }
    }
    for (uint32_t b = 0; b < bridge_edges; b++) {
        uint32_t u = rng_next(&seed) % half_n;
        uint32_t v = half_n + (rng_next(&seed) % half_n);
        sizes[ni] = 2;
        pins[ni * 2] = u;
        pins[ni * 2 + 1] = v;
        weights[ni] = 1 + static_cast<int32_t>(rng_next(&seed) % 2);
        ni++;
    }

    Netlist nl = build_netlist(n, ni, sizes, pins, weights);
    free(sizes);
    free(pins);
    free(weights);
    return nl;
}

static Netlist gen_circuit_netlist(uint64_t seed, uint32_t num_verts, uint32_t num_nets) {
    uint32_t *sizes = static_cast<uint32_t *>(malloc(num_nets * sizeof(uint32_t)));
    uint32_t *pins = static_cast<uint32_t *>(malloc(num_nets * 6 * sizeof(uint32_t)));
    int32_t *weights = static_cast<int32_t *>(malloc(num_nets * sizeof(int32_t)));

    uint32_t pcur = 0;
    for (uint32_t ni = 0; ni < num_nets; ni++) {
        uint32_t k = 2 + (rng_next(&seed) % 4);
        sizes[ni] = k;
        weights[ni] = 1 + static_cast<int32_t>(rng_next(&seed) % 3);
        uint32_t anchor = rng_next(&seed) % num_verts;
        for (uint32_t j = 0; j < k; j++) {
            uint32_t offset = rng_next(&seed) % 24;
            pins[pcur++] = (anchor + offset) % num_verts;
        }
    }

    Netlist nl = build_netlist(num_verts, num_nets, sizes, pins, weights);
    free(sizes);
    free(pins);
    free(weights);
    return nl;
}

extern "C" uint64_t benchmark(void) {
    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 2; round++) {
        glorp_heap_reset();
        uint64_t seed = 0x4b4c464d42495331ULL ^ (static_cast<uint64_t>(round) * 0x9e3779b97f4a7c15ULL);

        Netlist nl1 = gen_planted_graph(seed, 220, 6, 44);
        BisectReport r1 = run_kl_fm_bisect(nl1, seed ^ 0x101);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(r1.initial_cut));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(r1.final_cut));
        h = glorp_fnv1a64_u64(h, r1.count0);
        h = glorp_fnv1a64_u64(h, r1.passes_run);
        h = glorp_fnv1a64_u64(h, r1.total_moves);
        h = glorp_fnv1a64_u64(h, r1.digest);

        Netlist nl2 = gen_circuit_netlist(seed + 19, 460, 920);
        BisectReport r2 = run_kl_fm_bisect(nl2, seed ^ 0x202);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(r2.initial_cut));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(r2.final_cut));
        h = glorp_fnv1a64_u64(h, r2.count0);
        h = glorp_fnv1a64_u64(h, r2.passes_run);
        h = glorp_fnv1a64_u64(h, r2.digest);
    }

    return h;
}
