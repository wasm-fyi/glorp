#include "vina.h"
#include "yyjson.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static const float XS_RADIUS[XS_TYPE_COUNT] = {
    1.90f, /* C_H */
    1.90f, /* C_P */
    1.80f, /* N_D */
    1.80f, /* N_A */
    1.70f, /* O_D */
    1.70f, /* O_A */
    1.70f, /* O_DA */
    1.75f  /* HAL */
};

static inline bool xs_is_hydrophobic(uint8_t t) {
    return t == XS_C_H || t == XS_HAL;
}

static inline bool xs_is_donor(uint8_t t) {
    return t == XS_N_D || t == XS_O_D || t == XS_O_DA;
}

static inline bool xs_is_acceptor(uint8_t t) {
    return t == XS_N_A || t == XS_O_A || t == XS_O_DA;
}

static inline bool xs_hbond_pair(uint8_t a, uint8_t b) {
    return (xs_is_donor(a) && xs_is_acceptor(b)) || (xs_is_acceptor(a) && xs_is_donor(b));
}

static uint8_t parse_xs_str(const char *s) {
    if (!s) return XS_C_H;
    if (strcmp(s, "C_H") == 0) return XS_C_H;
    if (strcmp(s, "C_P") == 0) return XS_C_P;
    if (strcmp(s, "N_D") == 0) return XS_N_D;
    if (strcmp(s, "N_A") == 0) return XS_N_A;
    if (strcmp(s, "O_D") == 0) return XS_O_D;
    if (strcmp(s, "O_A") == 0) return XS_O_A;
    if (strcmp(s, "O_DA") == 0) return XS_O_DA;
    return XS_HAL;
}

/* Kinase-like ATP binding cleft + drug-like ligand descriptor parsed via yyjson */
static const char *DOCKING_MANIFEST_JSON =
"{"
"\"pocket_center\":[0.0,0.0,0.0],"
"\"receptor_anchors\":["
"  {\"x\":-5.2,\"y\": 1.8,\"z\": 0.4,\"t\":\"O_A\"},"
"  {\"x\":-5.8,\"y\": 0.5,\"z\":-0.2,\"t\":\"C_P\"},"
"  {\"x\":-5.1,\"y\":-1.3,\"z\": 0.2,\"t\":\"N_D\"},"
"  {\"x\": 4.8,\"y\": 2.2,\"z\":-0.6,\"t\":\"N_D\"},"
"  {\"x\": 5.2,\"y\": 0.4,\"z\": 0.5,\"t\":\"O_DA\"},"
"  {\"x\": 0.5,\"y\": 4.3,\"z\": 0.3,\"t\":\"C_H\"},"
"  {\"x\":-1.2,\"y\": 4.5,\"z\":-0.8,\"t\":\"C_H\"},"
"  {\"x\": 1.8,\"y\":-4.2,\"z\": 0.7,\"t\":\"C_H\"},"
"  {\"x\":-1.4,\"y\":-4.4,\"z\":-0.5,\"t\":\"C_H\"},"
"  {\"x\": 0.2,\"y\": 0.6,\"z\": 4.4,\"t\":\"C_H\"},"
"  {\"x\":-0.5,\"y\":-0.4,\"z\":-4.3,\"t\":\"C_H\"},"
"  {\"x\": 2.9,\"y\": 3.1,\"z\": 2.6,\"t\":\"O_A\"}"
"],"
"\"ligand_atoms\":["
"  {\"x\":-3.2,\"y\": 0.0,\"z\": 0.0,\"t\":\"C_P\"},"
"  {\"x\":-3.9,\"y\": 1.2,\"z\": 0.1,\"t\":\"N_D\"},"
"  {\"x\":-3.8,\"y\":-1.2,\"z\":-0.1,\"t\":\"N_A\"},"
"  {\"x\":-1.8,\"y\": 0.0,\"z\": 0.0,\"t\":\"C_H\"},"
"  {\"x\":-1.1,\"y\": 1.2,\"z\": 0.1,\"t\":\"C_H\"},"
"  {\"x\":-1.1,\"y\":-1.2,\"z\":-0.1,\"t\":\"C_H\"},"
"  {\"x\": 0.3,\"y\": 1.2,\"z\": 0.1,\"t\":\"C_H\"},"
"  {\"x\": 0.3,\"y\":-1.2,\"z\":-0.1,\"t\":\"C_H\"},"
"  {\"x\": 1.0,\"y\": 0.0,\"z\": 0.0,\"t\":\"C_P\"},"
"  {\"x\": 2.4,\"y\": 0.1,\"z\": 0.2,\"t\":\"O_A\"},"
"  {\"x\": 3.1,\"y\": 1.3,\"z\": 0.4,\"t\":\"C_P\"},"
"  {\"x\": 4.4,\"y\": 1.2,\"z\": 0.9,\"t\":\"N_D\"},"
"  {\"x\": 5.2,\"y\": 0.0,\"z\": 1.2,\"t\":\"C_H\"},"
"  {\"x\": 4.7,\"y\":-1.2,\"z\": 0.7,\"t\":\"HAL\"}"
"],"
"\"rot_bonds\":["
"  {\"piv\":8,\"ax\":9,\"mask\":15872},"
"  {\"piv\":9,\"ax\":10,\"mask\":14336},"
"  {\"piv\":10,\"ax\":11,\"mask\":12288},"
"  {\"piv\":11,\"ax\":12,\"mask\":8192}"
"]"
"}";

DockingSystem *parse_and_build_system(uint64_t *rng) {
    DockingSystem *sys = (DockingSystem *)glorp_calloc(1, sizeof(DockingSystem));

    yyjson_doc *doc = yyjson_read(DOCKING_MANIFEST_JSON, strlen(DOCKING_MANIFEST_JSON), 0);
    if (!doc) __builtin_trap();
    yyjson_val *root = yyjson_doc_get_root(doc);

    yyjson_val *rec_arr = yyjson_obj_get(root, "receptor_anchors");
    size_t idx, max;
    yyjson_val *item;
    yyjson_arr_foreach(rec_arr, idx, max, item) {
        if (sys->n_rec >= MAX_REC_ATOMS) break;
        Atom3D *a = &sys->rec_atoms[sys->n_rec++];
        a->x = (float)yyjson_get_num(yyjson_obj_get(item, "x"));
        a->y = (float)yyjson_get_num(yyjson_obj_get(item, "y"));
        a->z = (float)yyjson_get_num(yyjson_obj_get(item, "z"));
        a->xs_type = parse_xs_str(yyjson_get_str(yyjson_obj_get(item, "t")));
        sys->json_atoms_parsed++;
    }

    yyjson_val *lig_arr = yyjson_obj_get(root, "ligand_atoms");
    yyjson_arr_foreach(lig_arr, idx, max, item) {
        if (sys->n_lig >= MAX_LIG_ATOMS) break;
        Atom3D *a = &sys->lig_ref[sys->n_lig++];
        a->x = (float)yyjson_get_num(yyjson_obj_get(item, "x"));
        a->y = (float)yyjson_get_num(yyjson_obj_get(item, "y"));
        a->z = (float)yyjson_get_num(yyjson_obj_get(item, "z"));
        a->xs_type = parse_xs_str(yyjson_get_str(yyjson_obj_get(item, "t")));
        sys->json_atoms_parsed++;
    }

    yyjson_val *rot_arr = yyjson_obj_get(root, "rot_bonds");
    yyjson_arr_foreach(rot_arr, idx, max, item) {
        if (sys->n_rot >= MAX_ROT_BONDS) break;
        RotatableBond *rb = &sys->rot_bonds[sys->n_rot++];
        rb->pivot_atom = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "piv"));
        rb->axis_atom  = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "ax"));
        rb->subtree_mask = yyjson_get_uint(yyjson_obj_get(item, "mask"));
    }
    yyjson_doc_free(doc);

    /* Add procedural receptor shell wall atoms surrounding the cleft (r in [5.4, 9.2] A) */
    for (int k = 0; k < 120 && sys->n_rec < MAX_REC_ATOMS; k++) {
        uint64_t r1 = glorp_splitmix64(rng);
        uint64_t r2 = glorp_splitmix64(rng);
        float theta = ((float)(r1 & 0xFFFFu) / 65535.0f) * 6.2831853f;
        float cos_p = ((float)((r1 >> 16) & 0xFFFFu) / 32767.5f) - 1.0f;
        float arg = 1.0f - cos_p * cos_p;
        float sin_p = sqrtf(arg > 0.0f ? arg : 0.0f);
        float rad = 5.4f + ((float)(r2 & 0xFFFFu) / 65535.0f) * 3.8f;

        float px = rad * sin_p * cosf(theta) + 1.2f;
        float py = rad * sin_p * sinf(theta);
        float pz = rad * cos_p;
        /* Leave binding cleft open along the ligand axis */
        if (px > -3.5f && px < 7.2f && fabsf(py) < 3.0f && fabsf(pz) < 2.8f) continue;

        Atom3D *a = &sys->rec_atoms[sys->n_rec++];
        a->x = px;
        a->y = py;
        a->z = pz;
        uint32_t tc = (uint32_t)((r2 >> 16) % 10u);
        a->xs_type = (tc < 6u) ? XS_C_H : ((tc == 6u) ? XS_C_P : ((tc == 7u) ? XS_N_D : ((tc == 8u) ? XS_O_A : XS_O_DA)));
    }

    /* Compute flexible non-bonded intramolecular pair mask (only pairs separated by >= 1 rotatable bond) */
    for (int i = 0; i < sys->n_lig; i++) {
        uint64_t mask = 0;
        for (int j = i + 1; j < sys->n_lig; j++) {
            bool flexible_pair = false;
            for (int r = 0; r < sys->n_rot; r++) {
                bool in_i = (sys->rot_bonds[r].subtree_mask & (1ULL << i)) != 0;
                bool in_j = (sys->rot_bonds[r].subtree_mask & (1ULL << j)) != 0;
                if (in_i != in_j) {
                    flexible_pair = true;
                    break;
                }
            }
            if (!flexible_pair) continue;
            float dx = sys->lig_ref[i].x - sys->lig_ref[j].x;
            float dy = sys->lig_ref[i].y - sys->lig_ref[j].y;
            float dz = sys->lig_ref[i].z - sys->lig_ref[j].z;
            float d2 = dx * dx + dy * dy + dz * dz;
            if (d2 > 8.4f) { /* > ~2.9 A: 1-4+ flexible pair */
                mask |= (1ULL << j);
            }
        }
        sys->nonbond_mask[i] = mask;
    }

    return sys;
}

static inline float fast_exp_neg(float x) {
    /* Deterministic exp(-x) for x >= 0 using math.h expf */
    if (x > 25.0f) return 0.0f;
    return expf(-x);
}

AffinityGridBox *build_affinity_grids_simd(const DockingSystem *sys) {
    AffinityGridBox *box = (AffinityGridBox *)glorp_calloc(1, sizeof(AffinityGridBox));
    box->spacing = GRID_SPACING;
    box->origin[0] = -0.5f * (float)(GRID_NX - 1) * GRID_SPACING;
    box->origin[1] = -0.5f * (float)(GRID_NY - 1) * GRID_SPACING;
    box->origin[2] = -0.5f * (float)(GRID_NZ - 1) * GRID_SPACING;

    for (int t = 0; t < XS_TYPE_COUNT; t++) {
        box->grids[t] = (float *)glorp_malloc((size_t)GRID_CELLS * sizeof(float));
    }

    /* Pre-pack receptor coordinates into aligned arrays for SIMD 4-at-a-time evaluation */
    float rx[MAX_REC_ATOMS] __attribute__((aligned(16)));
    float ry[MAX_REC_ATOMS] __attribute__((aligned(16)));
    float rz[MAX_REC_ATOMS] __attribute__((aligned(16)));
    float rrad[MAX_REC_ATOMS] __attribute__((aligned(16)));
    int n_rec = sys->n_rec;
    int n_pad = (n_rec + 3) & ~3;
    for (int i = 0; i < n_pad; i++) {
        if (i < n_rec) {
            rx[i] = sys->rec_atoms[i].x;
            ry[i] = sys->rec_atoms[i].y;
            rz[i] = sys->rec_atoms[i].z;
            rrad[i] = XS_RADIUS[sys->rec_atoms[i].xs_type];
        } else {
            rx[i] = 1000.0f;
            ry[i] = 1000.0f;
            rz[i] = 1000.0f;
            rrad[i] = 1.0f;
        }
    }

    const v128_t vw_g1 = wasm_f32x4_splat(VINA_W_GAUSS1);
    const v128_t vw_g2 = wasm_f32x4_splat(VINA_W_GAUSS2);
    const v128_t vw_rep = wasm_f32x4_splat(VINA_W_REPULSION);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_four = wasm_f32x4_splat(4.0f);
    const v128_t v_three = wasm_f32x4_splat(3.0f);
    const v128_t v_half = wasm_f32x4_splat(0.5f);
    const v128_t v_cutoff2 = wasm_f32x4_splat(64.0f); /* 8.0 A squared */

    for (int t = 0; t < XS_TYPE_COUNT; t++) {
        float *grid = box->grids[t];
        const float r_lig = XS_RADIUS[t];
        const v128_t v_rlig = wasm_f32x4_splat(r_lig);
        bool lig_hydro = xs_is_hydrophobic((uint8_t)t);

        for (int ix = 0; ix < GRID_NX; ix++) {
            float gx = box->origin[0] + (float)ix * box->spacing;
            v128_t vgx = wasm_f32x4_splat(gx);
            for (int iy = 0; iy < GRID_NY; iy++) {
                float gy = box->origin[1] + (float)iy * box->spacing;
                v128_t vgy = wasm_f32x4_splat(gy);
                int row_base = (ix * GRID_NY + iy) * GRID_NZ;

                for (int iz = 0; iz < GRID_NZ; iz++) {
                    float gz = box->origin[2] + (float)iz * box->spacing;
                    v128_t vgz = wasm_f32x4_splat(gz);
                    v128_t v_steric = v_zero;
                    float chem_sum = 0.0f;

                    for (int k = 0; k < n_pad; k += 4) {
                        v128_t dx = wasm_f32x4_sub(vgx, wasm_v128_load(rx + k));
                        v128_t dy = wasm_f32x4_sub(vgy, wasm_v128_load(ry + k));
                        v128_t dz = wasm_f32x4_sub(vgz, wasm_v128_load(rz + k));

                        v128_t d2 = wasm_f32x4_mul(dx, dx);
                        d2 = wasm_f32x4_relaxed_madd(dy, dy, d2);
                        d2 = wasm_f32x4_relaxed_madd(dz, dz, d2);

                        if (wasm_i32x4_all_true(wasm_f32x4_gt(d2, v_cutoff2))) {
                            continue;
                        }

                        v128_t dist = wasm_f32x4_sqrt(d2);
                        v128_t opt_r = wasm_f32x4_add(v_rlig, wasm_v128_load(rrad + k));
                        v128_t d = wasm_f32x4_sub(dist, opt_r);

                        /* Repulsion: d < 0 ? d^2 : 0 */
                        v128_t rep_mask = wasm_f32x4_lt(d, v_zero);
                        v128_t rep_term = wasm_v128_and(wasm_f32x4_mul(d, d), rep_mask);
                        v_steric = wasm_f32x4_relaxed_madd(vw_rep, rep_term, v_steric);

                        /* Gauss1 & Gauss2 terms */
                        v128_t d_s1 = wasm_f32x4_mul(d, wasm_f32x4_splat(2.0f));
                        v128_t g1_arg = wasm_f32x4_mul(d_s1, d_s1);
                        v128_t d_m3 = wasm_f32x4_sub(d, v_three);
                        v128_t d_s2 = wasm_f32x4_mul(d_m3, v_half);
                        v128_t g2_arg = wasm_f32x4_mul(d_s2, d_s2);

                        float a1[4], a2[4], d_arr[4];
                        wasm_v128_store(a1, g1_arg);
                        wasm_v128_store(a2, g2_arg);
                        wasm_v128_store(d_arr, d);

                        v128_t g1 = wasm_f32x4_make(
                            fast_exp_neg(a1[0]), fast_exp_neg(a1[1]),
                            fast_exp_neg(a1[2]), fast_exp_neg(a1[3])
                        );
                        v128_t g2 = wasm_f32x4_make(
                            fast_exp_neg(a2[0]), fast_exp_neg(a2[1]),
                            fast_exp_neg(a2[2]), fast_exp_neg(a2[3])
                        );
                        v_steric = wasm_f32x4_relaxed_madd(vw_g1, g1, v_steric);
                        v_steric = wasm_f32x4_relaxed_madd(vw_g2, g2, v_steric);

                        /* Hydrophobic and H-bond chemical terms */
                        v128_t in_cut = wasm_f32x4_le(d2, v_cutoff2);
                        int mask = (int)wasm_i32x4_bitmask(in_cut);
                        if (mask) {
                            for (int lane = 0; lane < 4; lane++) {
                                int rk = k + lane;
                                if (rk >= n_rec || !(mask & (1 << lane))) continue;
                                float dj = d_arr[lane];
                                uint8_t rt = sys->rec_atoms[rk].xs_type;
                                if (lig_hydro && xs_is_hydrophobic(rt)) {
                                    float h = (dj >= 1.5f) ? 0.0f : ((dj <= 0.5f) ? 1.0f : (1.5f - dj));
                                    chem_sum += VINA_W_HYDROPHOBIC * h;
                                }
                                if (xs_hbond_pair((uint8_t)t, rt)) {
                                    float hb = (dj >= 0.0f) ? 0.0f : ((dj <= -0.7f) ? 1.0f : (-dj / 0.7f));
                                    chem_sum += VINA_W_HBOND * hb;
                                }
                            }
                        }
                        (void)v_four;
                    }

                    float st[4];
                    wasm_v128_store(st, v_steric);
                    float val = st[0] + st[1] + st[2] + st[3] + chem_sum;
                    /* Smooth soft-core compression above 30 kcal/mol preserving repulsion gradient */
                    if (val > 30.0f) val = 30.0f + 0.1f * (val - 30.0f);
                    grid[row_base + iz] = val;
                }
            }
        }
    }

    return box;
}
