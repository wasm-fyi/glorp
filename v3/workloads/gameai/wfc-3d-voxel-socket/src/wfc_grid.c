#include "wfc.h"
#include "glorp_shim.h"
#include "string.h"

static inline int32_t idx3(int32_t x, int32_t y, int32_t z) {
    return (y * WFC_GRID_Z + z) * WFC_GRID_X + x;
}

static uint64_t mask_for_proto(const WfcRuleset *rules, const char *name_prefix) {
    uint64_t m = 0;
    size_t plen = strlen(name_prefix);
    for (int32_t s = 0; s < rules->num_states; s++) {
        const char *pn = rules->protos[rules->states[s].proto_id].name;
        if (strncmp(pn, name_prefix, plen) == 0) {
            m |= (1ULL << s);
        }
    }
    return m;
}

static uint64_t mask_for_bottom_socket(const WfcRuleset *rules, const char *sock) {
    uint64_t m = 0;
    for (int32_t s = 0; s < rules->num_states; s++) {
        if (strcmp(rules->states[s].sockets[FACE_NY], sock) == 0) {
            m |= (1ULL << s);
        }
    }
    return m;
}

static uint64_t mask_for_top_socket(const WfcRuleset *rules, const char *sock) {
    uint64_t m = 0;
    for (int32_t s = 0; s < rules->num_states; s++) {
        if (strcmp(rules->states[s].sockets[FACE_PY], sock) == 0) {
            m |= (1ULL << s);
        }
    }
    return m;
}

void wfc_grid_init(WfcGrid *g, const WfcRuleset *rules, uint64_t seed, int32_t biome_mode) {
    memset(g, 0, sizeof(*g));
    g->rules = rules;
    g->rng = seed;

    for (int32_t i = 0; i < WFC_CELLS; i++) {
        g->domains[i] = rules->all_mask;
        g->collapsed[i] = 255;
    }

    uint64_t air_m = mask_for_proto(rules, "air");
    uint64_t ground_m = mask_for_bottom_socket(rules, "v1");
    uint64_t roof_m = mask_for_top_socket(rules, "v0");
    uint64_t pillar_m = mask_for_proto(rules, "pillar_base") | mask_for_proto(rules, "pillar_shaft");
    uint64_t pad_m = mask_for_proto(rules, "courtyard_pad") | mask_for_proto(rules, "ground_slab");

    for (int32_t y = 0; y < WFC_GRID_Y; y++) {
        for (int32_t z = 0; z < WFC_GRID_Z; z++) {
            for (int32_t x = 0; x < WFC_GRID_X; x++) {
                int32_t c = idx3(x, y, z);
                if (y == 0) {
                    /* Floor layer sits on foundation */
                    g->domains[c] &= ground_m;
                }
                if (y == WFC_GRID_Y - 1) {
                    /* Top skyline layer must expose open air above */
                    g->domains[c] &= roof_m;
                }
                /* Perimeter air apron on outer ring above ground for clean silhouette */
                if ((x == 0 || x == WFC_GRID_X - 1 || z == 0 || z == WFC_GRID_Z - 1) && y >= 2) {
                    g->domains[c] &= (air_m | mask_for_proto(rules, "roof_cap"));
                }
            }
        }
    }

    /* Seed distinct architectural motifs per biome_mode */
    if (biome_mode == 0) {
        g->domains[idx3(3, 0, 3)] &= pad_m;
        g->domains[idx3(4, 0, 4)] &= pad_m;
        g->domains[idx3(2, 1, 2)] &= pillar_m;
    } else if (biome_mode == 1) {
        g->domains[idx3(2, 0, 2)] &= pillar_m;
        g->domains[idx3(5, 0, 2)] &= pillar_m;
        g->domains[idx3(2, 0, 5)] &= pillar_m;
        g->domains[idx3(5, 0, 5)] &= pillar_m;
    } else if (biome_mode == 2) {
        g->domains[idx3(3, 0, 4)] &= mask_for_proto(rules, "wall_arch");
        g->domains[idx3(4, 1, 4)] &= air_m;
    } else {
        g->domains[idx3(3, 0, 3)] &= mask_for_proto(rules, "foundation");
        g->domains[idx3(3, 2, 3)] &= mask_for_proto(rules, "pillar_cap");
    }
}

static void rollback_to(WfcGrid *g, int32_t mark) {
    while (g->trail_len > mark) {
        g->trail_len--;
        WfcTrailItem it = g->trail[g->trail_len];
        g->domains[it.cell] = it.prev_mask;
    }
}

static int32_t pick_min_entropy_cell(WfcGrid *g) {
    int32_t best = -1;
    float best_e = 1e30f;

    for (int32_t i = 0; i < WFC_CELLS; i++) {
        uint64_t m = g->domains[i];
        int cnt = __builtin_popcountll(m);
        if (cnt <= 1) continue;
        float noise = (float)(glorp_splitmix64(&g->rng) & 1023ULL) * 1e-5f;
        float ent = wfc_cell_entropy_simd(g->rules, m) + noise;
        if (ent < best_e) {
            best_e = ent;
            best = i;
        }
    }
    return best;
}

static uint8_t sample_weighted_state(WfcGrid *g, uint64_t mask) {
    float total = 0.0f;
    uint64_t m = mask;
    while (m != 0) {
        int b = __builtin_ctzll(m);
        m &= (m - 1ULL);
        total += g->rules->weights[b];
    }
    float r = ((float)(glorp_splitmix64(&g->rng) >> 40) / 16777216.0f) * total;
    float acc = 0.0f;
    uint8_t last = (uint8_t)__builtin_ctzll(mask);
    m = mask;
    while (m != 0) {
        int b = __builtin_ctzll(m);
        m &= (m - 1ULL);
        last = (uint8_t)b;
        acc += g->rules->weights[b];
        if (acc >= r) return (uint8_t)b;
    }
    return last;
}

int32_t wfc_solve(WfcGrid *g, int32_t max_steps) {
    g_active_grid = g;
    int32_t info = 0;
    if (wfc_try_propagate(-1, &info) < 0) {
        g->contradictions++;
        g->last_exn_info = info;
        return -1;
    }

    for (int32_t step = 0; step < max_steps; step++) {
        int32_t cell = pick_min_entropy_cell(g);
        if (cell < 0) {
            /* All cells collapsed to singletons! */
            for (int32_t i = 0; i < WFC_CELLS; i++) {
                g->collapsed[i] = (uint8_t)__builtin_ctzll(g->domains[i]);
            }
            return 1;
        }

        uint64_t dom = g->domains[cell];
        uint8_t chosen = sample_weighted_state(g, dom);

        if (g->stack_top < WFC_STACK_CAP) {
            WfcChoiceFrame *fr = &g->stack[g->stack_top++];
            fr->chosen_cell = (uint16_t)cell;
            fr->tried_state = chosen;
            fr->remaining_mask = dom & ~(1ULL << chosen);
            fr->trail_mark = g->trail_len;
        } else {
            /* Shift stack window if deep search exceeds frame cap */
            g->trail[g->trail_len].cell = (uint16_t)cell;
            g->trail[g->trail_len].prev_mask = dom;
            if (g->trail_len + 1 < WFC_TRAIL_CAP) g->trail_len++;
        }

        g->domains[cell] = (1ULL << chosen);
        if (wfc_try_propagate(cell, &info) < 0) {
            g->contradictions++;
            g->last_exn_info = info;

            /* Backtrack across rollback stack until a consistent alternative is found */
            bool recovered = false;
            while (g->stack_top > 0) {
                g->backtracks++;
                WfcChoiceFrame *fr = &g->stack[g->stack_top - 1];
                rollback_to(g, fr->trail_mark);
                if (fr->remaining_mask != 0) {
                    uint8_t alt = sample_weighted_state(g, fr->remaining_mask);
                    fr->tried_state = alt;
                    fr->remaining_mask &= ~(1ULL << alt);
                    g->domains[fr->chosen_cell] = (1ULL << alt);
                    if (wfc_try_propagate((int32_t)fr->chosen_cell, &info) == 0) {
                        recovered = true;
                        break;
                    }
                    g->contradictions++;
                    g->last_exn_info = info;
                } else {
                    g->stack_top--;
                }
            }
            if (!recovered) {
                return -2;
            }
        }
    }

    for (int32_t i = 0; i < WFC_CELLS; i++) {
        uint64_t m = g->domains[i];
        g->collapsed[i] = (m != 0) ? (uint8_t)__builtin_ctzll(m) : 0;
    }
    return 0;
}

uint32_t wfc_validate_and_stats(const WfcGrid *g, uint32_t *out_solid, uint32_t *out_struct) {
    uint32_t valid_edges = 0;
    uint32_t solid = 0;
    uint32_t structural = 0;
    const WfcRuleset *r = g->rules;

    for (int32_t y = 0; y < WFC_GRID_Y; y++) {
        for (int32_t z = 0; z < WFC_GRID_Z; z++) {
            for (int32_t x = 0; x < WFC_GRID_X; x++) {
                uint8_t s = g->collapsed[idx3(x, y, z)];
                if (s >= (uint8_t)r->num_states) continue;
                uint8_t fl = r->states[s].flags;
                if (fl & 1u) solid++;
                if (fl & 2u) structural++;

                if (x + 1 < WFC_GRID_X) {
                    uint8_t nx = g->collapsed[idx3(x + 1, y, z)];
                    if ((r->compat[s][FACE_PX] & (1ULL << nx)) != 0) valid_edges++;
                }
                if (z + 1 < WFC_GRID_Z) {
                    uint8_t nz = g->collapsed[idx3(x, y, z + 1)];
                    if ((r->compat[s][FACE_PZ] & (1ULL << nz)) != 0) valid_edges++;
                }
                if (y + 1 < WFC_GRID_Y) {
                    uint8_t ny = g->collapsed[idx3(x, y + 1, z)];
                    if ((r->compat[s][FACE_PY] & (1ULL << ny)) != 0) valid_edges++;
                }
            }
        }
    }
    *out_solid = solid;
    *out_struct = structural;
    return valid_edges;
}
