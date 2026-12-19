#include "packer_types.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float hsum_f32x4(v128_t v) {
    v128_t shuf = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v128_t s1 = wasm_f32x4_add(v, shuf);
    v128_t shuf2 = wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2);
    v128_t s2 = wasm_f32x4_add(s1, shuf2);
    return wasm_f32x4_extract_lane(s2, 0);
}

// Vectorized 1-atom vs 4-atoms energy kernel using Wasm 3.0 relaxed-simd!
// Evaluates soft-repulsive / attractive LJ 6-12 + Lazaridis-Karplus solvation + screened Coulomb.
static float eval_atom_vs_4(
    float ax, float ay, float az, float ar, float aeps, float aq, float adg, float alam,
    const Rotamer &rb, uint32_t j_base, v128_t active_mask) {

    v128_t vx = wasm_f32x4_sub(wasm_f32x4_splat(ax), wasm_v128_load(&rb.ax[j_base]));
    v128_t vy = wasm_f32x4_sub(wasm_f32x4_splat(ay), wasm_v128_load(&rb.ay[j_base]));
    v128_t vz = wasm_f32x4_sub(wasm_f32x4_splat(az), wasm_v128_load(&rb.az[j_base]));

    // d2 = vx*vx + vy*vy + vz*vz via relaxed FMA
    v128_t d2 = wasm_f32x4_mul(vx, vx);
    d2 = wasm_f32x4_relaxed_madd(vy, vy, d2);
    d2 = wasm_f32x4_relaxed_madd(vz, vz, d2);

    // Clamp d2 >= 0.36 A^2 and check cutoff d2 < 36.0 (6.0 A)
    v128_t d2_safe = wasm_f32x4_relaxed_max(d2, wasm_f32x4_splat(0.36f));
    v128_t in_cut = wasm_f32x4_lt(d2_safe, wasm_f32x4_splat(36.0f));
    v128_t mask = wasm_v128_and(active_mask, in_cut);

    if (!wasm_v128_any_true(mask)) return 0.0f;

    v128_t dist = wasm_f32x4_sqrt(d2_safe);
    v128_t vr_sum = wasm_f32x4_add(wasm_f32x4_splat(ar), wasm_v128_load(&rb.radius[j_base]));
    v128_t veps = wasm_f32x4_sqrt(wasm_f32x4_mul(wasm_f32x4_splat(aeps), wasm_v128_load(&rb.eps[j_base])));

    // LJ ratio s = r_sum / dist; clamp s <= 2.2 (soft-repulsive Rosetta fa_rep cap!)
    v128_t s = wasm_f32x4_div(vr_sum, dist);
    v128_t s_cap = wasm_f32x4_relaxed_min(s, wasm_f32x4_splat(2.15f));
    v128_t s2 = wasm_f32x4_mul(s_cap, s_cap);
    v128_t s6 = wasm_f32x4_mul(s2, wasm_f32x4_mul(s2, s2));
    v128_t s12 = wasm_f32x4_mul(s6, s6);

    // e_lj = eps * (0.55 * s12 - 2.0 * s6)
    v128_t lj_term = wasm_f32x4_relaxed_madd(wasm_f32x4_splat(0.55f), s12, wasm_f32x4_mul(wasm_f32x4_splat(-2.0f), s6));
    v128_t e_lj = wasm_f32x4_mul(veps, lj_term);

    // Screened Coulomb: 332 * q1 * q2 / (4.0 * d2) = 83.0 * q1 * q2 / d2
    v128_t qq = wasm_f32x4_mul(wasm_f32x4_splat(83.0f * aq), wasm_v128_load(&rb.charge[j_base]));
    v128_t e_elec = wasm_f32x4_div(qq, d2_safe);

    // Lazaridis-Karplus solvation penalty approximation: 0.08 * |dg1 + dg2| / (1 + (dist - r_sum)^2 / lam^2)
    v128_t dr = wasm_f32x4_sub(dist, vr_sum);
    v128_t dr_pos = wasm_f32x4_relaxed_max(dr, wasm_f32x4_splat(0.0f));
    v128_t vlam = wasm_f32x4_splat(alam);
    v128_t u = wasm_f32x4_div(dr_pos, vlam);
    v128_t denom = wasm_f32x4_relaxed_madd(u, u, wasm_f32x4_splat(1.0f));
    v128_t lk_num = wasm_f32x4_mul(
        wasm_f32x4_splat(0.06f),
        wasm_f32x4_abs(wasm_f32x4_add(wasm_f32x4_splat(adg), wasm_v128_load(&rb.lk_dgfree[j_base]))));
    v128_t e_sol = wasm_f32x4_div(lk_num, denom);

    v128_t tot = wasm_f32x4_add(e_lj, wasm_f32x4_add(e_elec, e_sol));
    v128_t masked = wasm_i32x4_relaxed_laneselect(tot, wasm_f32x4_splat(0.0f), mask);
    return hsum_f32x4(masked);
}

static float pair_rotamer_energy(const Rotamer &ra, const Rotamer &rb) {
    float sum = 0.0f;
    uint8_t na = ra.n_atoms;
    uint8_t nb = rb.n_atoms;

    for (uint8_t ia = 0; ia < na; ia++) {
        for (uint8_t jb = 0; jb < nb; jb += 4) {
            int32_t m0 = (jb + 0 < nb) ? -1 : 0;
            int32_t m1 = (jb + 1 < nb) ? -1 : 0;
            int32_t m2 = (jb + 2 < nb) ? -1 : 0;
            int32_t m3 = (jb + 3 < nb) ? -1 : 0;
            v128_t active = wasm_i32x4_make(m0, m1, m2, m3);
            sum += eval_atom_vs_4(
                ra.ax[ia], ra.ay[ia], ra.az[ia],
                ra.radius[ia], ra.eps[ia], ra.charge[ia],
                ra.lk_dgfree[ia], ra.lk_lambda[ia],
                rb, jb, active);
        }
    }
    return sum;
}

static float one_body_backbone_clash(const PackerProblem &prob, uint32_t pos, const Rotamer &rot) {
    // Evaluate rotamer atoms against nearby backbone N, CA, C, O atoms (skip own residue's N, CA, C)
    float e = rot.e_dunbrack;
    const BackboneRes &self_bb = prob.bb[pos];

    for (uint32_t j = 0; j < NUM_POSITIONS; j++) {
        if (j == pos) continue;
        const BackboneRes &other = prob.bb[j];
        float dx = self_bb.ca.x - other.ca.x;
        float dy = self_bb.ca.y - other.ca.y;
        float dz = self_bb.ca.z - other.ca.z;
        if (dx * dx + dy * dy + dz * dz > 121.0f) continue;

        const Vec3f bb_pts[4] = {other.n, other.ca, other.c, other.o};
        const float bb_rad[4] = {1.65f, 1.95f, 1.85f, 1.52f};
        const float bb_q[4]   = {-0.30f, 0.10f, 0.45f, -0.50f};

        for (uint8_t ia = 1; ia < rot.n_atoms; ia++) {
            for (int b = 0; b < 4; b++) {
                float rx = rot.ax[ia] - bb_pts[b].x;
                float ry = rot.ay[ia] - bb_pts[b].y;
                float rz = rot.az[ia] - bb_pts[b].z;
                float d2 = rx * rx + ry * ry + rz * rz;
                if (d2 >= 25.0f) continue;
                if (d2 < 0.36f) d2 = 0.36f;
                float d = sqrtf(d2);
                float rsum = rot.radius[ia] + bb_rad[b];
                float s = rsum / d;
                if (s > 2.1f) s = 2.1f;
                float s2 = s * s;
                float s6 = s2 * s2 * s2;
                float s12 = s6 * s6;
                e += 0.15f * (0.5f * s12 - 2.0f * s6);
                e += (83.0f * rot.charge[ia] * bb_q[b]) / d2;
            }
        }
    }
    return e;
}

void compute_energy_matrices(PackerProblem &prob) {
    // 1. One-body energies
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
        uint8_t nr = prob.bb[i].num_rotamers;
        for (uint8_t r = 0; r < nr; r++) {
            const Rotamer &rot = prob.rotamers[i * MAX_ROTAMERS + r];
            prob.e1[i * MAX_ROTAMERS + r] = one_body_backbone_clash(prob, i, rot);
        }
    }

    // 2. Count interacting position pairs (CB-CB <= 12.5 A)
    uint32_t cap_edges = (NUM_POSITIONS * (NUM_POSITIONS - 1u)) / 2u;
    prob.edges = (NeighborEdge *)glorp_calloc(cap_edges, sizeof(NeighborEdge));
    prob.num_edges = 0;

    uint32_t deg[NUM_POSITIONS] = {0};
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
        for (uint32_t j = i + 1; j < NUM_POSITIONS; j++) {
            float dx = prob.bb[i].cb.x - prob.bb[j].cb.x;
            float dy = prob.bb[i].cb.y - prob.bb[j].cb.y;
            float dz = prob.bb[i].cb.z - prob.bb[j].cb.z;
            if (dx * dx + dy * dy + dz * dz > 156.25f) continue;

            NeighborEdge &ed = prob.edges[prob.num_edges++];
            ed.pos_a = (uint16_t)i;
            ed.pos_b = (uint16_t)j;
            ed.r_a = prob.bb[i].num_rotamers;
            ed.r_b = prob.bb[j].num_rotamers;
            ed.e2 = (float *)glorp_malloc(sizeof(float) * ed.r_a * ed.r_b);

            for (uint16_t ra = 0; ra < ed.r_a; ra++) {
                const Rotamer &rot_a = prob.rotamers[i * MAX_ROTAMERS + ra];
                for (uint16_t rb = 0; rb < ed.r_b; rb++) {
                    const Rotamer &rot_b = prob.rotamers[j * MAX_ROTAMERS + rb];
                    ed.e2[ra * ed.r_b + rb] = pair_rotamer_energy(rot_a, rot_b);
                }
            }
            deg[i]++;
            deg[j]++;
        }
    }

    // 3. Build CSR adjacency list over edges for fast incremental DEE & SA
    prob.adj_offsets = (uint32_t *)glorp_malloc(sizeof(uint32_t) * (NUM_POSITIONS + 1));
    uint32_t total_adj = 0;
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) {
        prob.adj_offsets[i] = total_adj;
        total_adj += deg[i];
    }
    prob.adj_offsets[NUM_POSITIONS] = total_adj;

    prob.adj_edge_idx = (uint32_t *)glorp_malloc(sizeof(uint32_t) * total_adj);
    prob.adj_other_pos = (uint16_t *)glorp_malloc(sizeof(uint16_t) * total_adj);
    prob.adj_is_first = (uint8_t *)glorp_malloc(sizeof(uint8_t) * total_adj);

    uint32_t cur[NUM_POSITIONS];
    for (uint32_t i = 0; i < NUM_POSITIONS; i++) cur[i] = prob.adj_offsets[i];

    for (uint32_t e = 0; e < prob.num_edges; e++) {
        uint16_t a = prob.edges[e].pos_a;
        uint16_t b = prob.edges[e].pos_b;

        uint32_t pa = cur[a]++;
        prob.adj_edge_idx[pa] = e;
        prob.adj_other_pos[pa] = b;
        prob.adj_is_first[pa] = 1;

        uint32_t pb = cur[b]++;
        prob.adj_edge_idx[pb] = e;
        prob.adj_other_pos[pb] = a;
        prob.adj_is_first[pb] = 0;
    }
}
