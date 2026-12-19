#include "packer_types.hpp"
#include "glorp_shim.h"
#include <math.h>

static inline float edge_e2(const PackerProblem &prob, uint32_t adj_idx, uint8_t r_self, uint8_t r_other) {
    const NeighborEdge &ed = prob.edges[prob.adj_edge_idx[adj_idx]];
    if (prob.adj_is_first[adj_idx]) {
        return ed.e2[(uint32_t)r_self * ed.r_b + r_other];
    } else {
        return ed.e2[(uint32_t)r_other * ed.r_b + r_self];
    }
}

static uint32_t count_alive_rotamers(const PackerProblem &prob) {
    uint32_t total = 0;
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
        for (uint8_t r = 0; r < prob.bb[i].num_rotamers; r++) {
            if (prob.rotamers[i * MAX_ROTAMERS + r].alive) total++;
        }
    }
    return total;
}

static uint32_t run_goldstein_dee(PackerProblem &prob, uint32_t &rounds) {
    uint32_t total_pruned = 0;
    bool changed = true;

    while (changed && rounds < 24u) {
        changed = false;
        rounds++;

        for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
            uint8_t nr = prob.bb[i].num_rotamers;
            // Count alive at i
            uint8_t alive_cnt = 0;
            for (uint8_t r = 0; r < nr; r++) {
                if (prob.rotamers[i * MAX_ROTAMERS + r].alive) alive_cnt++;
            }
            if (alive_cnt <= 1) continue;

            for (uint8_t r = 0; r < nr; r++) {
                if (!prob.rotamers[i * MAX_ROTAMERS + r].alive) continue;
                float e1_r = prob.e1[i * MAX_ROTAMERS + r];

                for (uint8_t t = 0; t < nr; t++) {
                    if (t == r || !prob.rotamers[i * MAX_ROTAMERS + t].alive) continue;
                    float diff = e1_r - prob.e1[i * MAX_ROTAMERS + t];

                    for (uint32_t a = prob.adj_offsets[i]; a < prob.adj_offsets[i + 1]; a++) {
                        uint16_t j = prob.adj_other_pos[a];
                        uint8_t nr_j = prob.bb[j].num_rotamers;
                        float min_j = 1e30f;
                        for (uint8_t s = 0; s < nr_j; s++) {
                            if (!prob.rotamers[j * MAX_ROTAMERS + s].alive) continue;
                            float d = edge_e2(prob, a, r, s) - edge_e2(prob, a, t, s);
                            if (d < min_j) min_j = d;
                        }
                        if (min_j < 1e29f) diff += min_j;
                    }

                    if (dee_prune_hinted(diff, 0.001f)) {
                        prob.rotamers[i * MAX_ROTAMERS + r].alive = false;
                        total_pruned++;
                        changed = true;
                        break;
                    }
                }
            }
        }
    }
    return total_pruned;
}

// Split DEE: prune rotamer r at i if for every alive rotamer u at some neighbor k,
// there exists an alternative t_u at i that beats r when k=u.
static uint32_t run_split_dee(PackerProblem &prob) {
    uint32_t pruned = 0;
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
        uint8_t nr = prob.bb[i].num_rotamers;
        uint8_t alive_cnt = 0;
        for (uint8_t r = 0; r < nr; r++) {
            if (prob.rotamers[i * MAX_ROTAMERS + r].alive) alive_cnt++;
        }
        if (alive_cnt <= 1) continue;

        for (uint8_t r = 0; r < nr; r++) {
            if (!prob.rotamers[i * MAX_ROTAMERS + r].alive) continue;
            float e1_r = prob.e1[i * MAX_ROTAMERS + r];

            // Try splitting on first 2 interacting neighbors with >= 2 alive rotamers
            uint32_t splits_tried = 0;
            for (uint32_t ak = prob.adj_offsets[i]; ak < prob.adj_offsets[i + 1] && splits_tried < 2; ak++) {
                uint16_t k = prob.adj_other_pos[ak];
                uint8_t nr_k = prob.bb[k].num_rotamers;
                uint8_t k_alive = 0;
                for (uint8_t u = 0; u < nr_k; u++) {
                    if (prob.rotamers[k * MAX_ROTAMERS + u].alive) k_alive++;
                }
                if (k_alive < 2) continue;
                splits_tried++;

                bool all_u_dominated = true;
                for (uint8_t u = 0; u < nr_k; u++) {
                    if (!prob.rotamers[k * MAX_ROTAMERS + u].alive) continue;
                    bool found_t = false;
                    for (uint8_t t = 0; t < nr; t++) {
                        if (t == r || !prob.rotamers[i * MAX_ROTAMERS + t].alive) continue;
                        float diff = e1_r - prob.e1[i * MAX_ROTAMERS + t];
                        diff += edge_e2(prob, ak, r, u) - edge_e2(prob, ak, t, u);
                        for (uint32_t aj = prob.adj_offsets[i]; aj < prob.adj_offsets[i + 1]; aj++) {
                            if (aj == ak) continue;
                            uint16_t j = prob.adj_other_pos[aj];
                            uint8_t nr_j = prob.bb[j].num_rotamers;
                            float min_j = 1e30f;
                            for (uint8_t s = 0; s < nr_j; s++) {
                                if (!prob.rotamers[j * MAX_ROTAMERS + s].alive) continue;
                                float d = edge_e2(prob, aj, r, s) - edge_e2(prob, aj, t, s);
                                if (d < min_j) min_j = d;
                            }
                            if (min_j < 1e29f) diff += min_j;
                        }
                        if (dee_prune_hinted(diff, 0.001f)) {
                            found_t = true;
                            break;
                        }
                    }
                    if (!found_t) {
                        all_u_dominated = false;
                        break;
                    }
                }
                if (all_u_dominated) {
                    prob.rotamers[i * MAX_ROTAMERS + r].alive = false;
                    pruned++;
                    break;
                }
            }
        }
    }
    return pruned;
}

static float total_state_energy(const PackerProblem &prob, const uint8_t *state) {
    float e = 0.0f;
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
        e += prob.e1[i * MAX_ROTAMERS + state[i]];
    }
    for (uint32_t idx = 0; idx < prob.num_edges; idx++) {
        const NeighborEdge &ed = prob.edges[idx];
        e += ed.e2[(uint32_t)state[ed.pos_a] * ed.r_b + state[ed.pos_b]];
    }
    return e;
}

static float delta_energy_single(const PackerProblem &prob, const uint8_t *state, uint32_t pos, uint8_t new_rot) {
    uint8_t old_rot = state[pos];
    if (new_rot == old_rot) return 0.0f;
    float de = prob.e1[pos * MAX_ROTAMERS + new_rot] - prob.e1[pos * MAX_ROTAMERS + old_rot];
    for (uint32_t a = prob.adj_offsets[pos]; a < prob.adj_offsets[pos + 1]; a++) {
        uint8_t r_other = state[prob.adj_other_pos[a]];
        de += edge_e2(prob, a, new_rot, r_other) - edge_e2(prob, a, old_rot, r_other);
    }
    return de;
}

PackerResult run_dee_and_annealing(PackerProblem &prob, uint64_t seed) {
    PackerResult res{};
    res.initial_rotamers = count_alive_rotamers(prob);

    uint8_t init_state[NUM_POSITIONS];
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) init_state[i] = 0;
    res.initial_energy = total_state_energy(prob, init_state);

    // Stage 1: Goldstein DEE + Split DEE
    run_goldstein_dee(prob, res.dee_rounds);
    res.alive_after_goldstein = count_alive_rotamers(prob);

    run_split_dee(prob);
    run_goldstein_dee(prob, res.dee_rounds);
    res.alive_after_split_dee = count_alive_rotamers(prob);

    // Build compact alive-rotamer lists per position for Simulated Annealing
    uint8_t alive_list[NUM_POSITIONS][MAX_ROTAMERS];
    uint8_t alive_cnt[NUM_POSITIONS];
    uint32_t variable_pos[NUM_POSITIONS];
    uint32_t num_var = 0;

    for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
        uint8_t k = 0;
        for (uint8_t r = 0; r < prob.bb[i].num_rotamers; r++) {
            if (prob.rotamers[i * MAX_ROTAMERS + r].alive) {
                alive_list[i][k++] = r;
            }
        }
        if (k == 0) alive_list[i][k++] = 0;
        alive_cnt[i] = k;
        if (k > 1) variable_pos[num_var++] = i;
    }

    // Stage 2: Multi-trajectory Simulated Annealing with Boltzmann RNG
    uint64_t rng = seed;
    float global_best_e = 1e30f;
    uint8_t global_best[NUM_POSITIONS];

    for (uint32_t traj = 0; traj < 4; traj++) {
        uint8_t cur[NUM_POSITIONS];
        for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
            uint8_t idx = (uint8_t)(glorp_splitmix64(&rng) % alive_cnt[i]);
            cur[i] = alive_list[i][idx];
        }
        float cur_e = total_state_energy(prob, cur);
        float best_e = cur_e;
        uint8_t best[NUM_POSITIONS];
        for (uint32_t i = 0; i < NUM_POSITIONS; i++) best[i] = cur[i];

        if (num_var > 0) {
            const uint32_t N_STEPS = 8000;
            const float T0 = 10.0f;
            const float Tf = 0.04f;
            const float alpha = powf(Tf / T0, 1.0f / (float)N_STEPS);
            float temp = T0;

            for (uint32_t step = 0; step < N_STEPS; step++) {
                uint32_t pos = variable_pos[(uint32_t)(glorp_splitmix64(&rng) % num_var)];
                uint8_t new_r = alive_list[pos][(uint8_t)(glorp_splitmix64(&rng) % alive_cnt[pos])];
                if (new_r == cur[pos]) {
                    temp *= alpha;
                    continue;
                }

                float de = delta_energy_single(prob, cur, pos, new_r);
                float u = (float)((glorp_splitmix64(&rng) >> 40) * (1.0 / 16777216.0));
                float prob_acc = (de <= 0.0f) ? 1.0f : expf(-de / temp);

                if (metropolis_accept_hinted(de, u, prob_acc)) {
                    cur[pos] = new_r;
                    cur_e += de;
                    res.sa_accepts++;
                    if (cur_e < best_e) {
                        best_e = cur_e;
                        for (uint32_t i = 0; i < NUM_POSITIONS; i++) best[i] = cur[i];
                    }
                }
                temp *= alpha;
            }
        }

        // Greedy 1-opt quench pass
        bool improved = true;
        while (improved) {
            improved = false;
            for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
                for (uint8_t k = 0; k < alive_cnt[i]; k++) {
                    uint8_t cand = alive_list[i][k];
                    float de = delta_energy_single(prob, best, i, cand);
                    if (de < -1e-4f) {
                        best[i] = cand;
                        best_e += de;
                        improved = true;
                    }
                }
            }
        }

        if (best_e < global_best_e) {
            global_best_e = best_e;
            for (uint32_t i = 0; i < NUM_POSITIONS; i++) global_best[i] = best[i];
        }
    }

    res.final_energy = total_state_energy(prob, global_best);
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) res.chosen[i] = global_best[i];
    return res;
}
