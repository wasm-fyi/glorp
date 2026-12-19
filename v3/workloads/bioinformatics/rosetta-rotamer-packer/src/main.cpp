#include "packer_types.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = glorp_fnv1a64_init();
    const uint64_t seeds[2] = {0x505E77A2026001ULL, 0x505E77A2026002ULL};

    for (int run = 0; run < 2; run++) {
        PackerProblem prob{};
        build_scaffold_and_rotamers(prob, seeds[run]);
        compute_energy_matrices(prob);
        PackerResult res = run_dee_and_annealing(prob, seeds[run] ^ 0x9E3779B97F4A7C15ULL);

        int32_t q_init = quantize_energy_sat((double)res.initial_energy);
        int32_t q_final = quantize_energy_sat((double)res.final_energy);

        uint64_t summary[8] = {
            res.initial_rotamers,
            res.alive_after_goldstein,
            res.alive_after_split_dee,
            res.dee_rounds,
            res.sa_accepts,
            prob.num_edges,
            (uint64_t)(int64_t)q_init,
            (uint64_t)(int64_t)q_final
        };
        digest = XXH64(summary, sizeof(summary), digest);
        digest = XXH64(res.chosen, sizeof(res.chosen), digest);

        // Hash selected 3D side-chain coordinates
        for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
            const Rotamer &rot = prob.rotamers[i * MAX_ROTAMERS + res.chosen[i]];
            int32_t coords[4] = {
                quantize_energy_sat((double)rot.ax[rot.n_atoms - 1]),
                quantize_energy_sat((double)rot.ay[rot.n_atoms - 1]),
                quantize_energy_sat((double)rot.az[rot.n_atoms - 1]),
                quantize_energy_sat((double)rot.e_dunbrack)
            };
            digest = XXH64(coords, sizeof(coords), digest);
        }
    }

    return digest;
}
