#include "cage.h"
#include <wasm_simd128.h>
#include <math.h>

#define PI_F 3.14159265358979323846f

static inline float dot2(Vec2 a, Vec2 b) { return a.x * b.x + a.y * b.y; }
static inline float cross2(Vec2 a, Vec2 b) { return a.x * b.y - a.y * b.x; }

void cage_precompute_edges(Cage2D *cage) {
    int n = cage->n;
    for (int i = 0; i < n; i++) {
        int j = (i + 1) % n;
        float dx = cage->v[j].x - cage->v[i].x;
        float dy = cage->v[j].y - cage->v[i].y;
        float len = sqrtf(dx * dx + dy * dy);
        cage->edge_len[i] = len;
        if (len > 1e-7f) {
            /* CCW polygon: outward normal is (dy, -dx) / len */
            cage->edge_normal[i].x = dy / len;
            cage->edge_normal[i].y = -dx / len;
        } else {
            cage->edge_normal[i].x = 0.0f;
            cage->edge_normal[i].y = 0.0f;
        }
    }
}

int point_in_cage(const Cage2D *cage, Vec2 p) {
    int inside = 0;
    int n = cage->n;
    for (int i = 0, j = n - 1; i < n; j = i++) {
        Vec2 vi = cage->v[i];
        Vec2 vj = cage->v[j];
        if (((vi.y > p.y) != (vj.y > p.y)) &&
            (p.x < (vj.x - vi.x) * (p.y - vi.y) / (vj.y - vi.y + 1e-12f) + vi.x)) {
            inside = !inside;
        }
    }
    return inside;
}

void compute_mvc_weights(const Cage2D *cage, Vec2 p, float *out_phi) {
    int n = cage->n;
    Vec2 s[MAX_CAGE_VERTS];
    float r[MAX_CAGE_VERTS];
    float t[MAX_CAGE_VERTS];

    for (int i = 0; i < n; i++) {
        s[i].x = cage->v[i].x - p.x;
        s[i].y = cage->v[i].y - p.y;
        r[i] = sqrtf(s[i].x * s[i].x + s[i].y * s[i].y);
        out_phi[i] = 0.0f;
        if (r[i] < 1e-5f) {
            out_phi[i] = 1.0f;
            return;
        }
    }

    for (int i = 0; i < n; i++) {
        int j = (i + 1) % n;
        float A = cross2(s[i], s[j]);
        float D = dot2(s[i], s[j]);
        float denom = r[i] * r[j] + D;
        if (fabsf(A) < 1e-5f && D < 0.0f) {
            float mu = r[i] / (r[i] + r[j]);
            out_phi[i] = 1.0f - mu;
            out_phi[j] = mu;
            return;
        }
        t[i] = (denom > 1e-9f) ? (A / denom) : 0.0f;
    }

    float w_sum = 0.0f;
    for (int i = 0; i < n; i++) {
        int prev = (i + n - 1) % n;
        float w = (t[prev] + t[i]) / r[i];
        out_phi[i] = w;
        w_sum += w;
    }
    if (fabsf(w_sum) > 1e-9f) {
        float inv = 1.0f / w_sum;
        for (int i = 0; i < n; i++) out_phi[i] *= inv;
    }
}

void compute_green_weights(const Cage2D *cage, Vec2 p, CageWeights *out_w) {
    int n = cage->n;
    for (int i = 0; i < MAX_CAGE_VERTS; i++) {
        out_w->phi[i] = 0.0f;
        out_w->psi[i] = 0.0f;
    }

    for (int j = 0; j < n; j++) {
        int j1 = (j + 1) % n;
        Vec2 a = { cage->v[j1].x - cage->v[j].x, cage->v[j1].y - cage->v[j].y };
        Vec2 b = { cage->v[j].x - p.x, cage->v[j].y - p.y };

        float Q = dot2(b, b);
        float S = dot2(a, a);
        float R = 2.0f * dot2(a, b);
        float BA = dot2(b, (Vec2){ a.y, -a.x }); /* b . (a_perp) where a_perp = normal * |a| */
        float SRT = sqrtf(S);
        float L0 = logf(Q > 1e-9f ? Q : 1e-9f);
        float L1 = logf((Q + S + R) > 1e-9f ? (Q + S + R) : 1e-9f);
        float A_sq = 4.0f * S * Q - R * R;
        float A = sqrtf(A_sq > 1e-8f ? A_sq : 1e-8f);
        float A0 = (float)atan2((double)R, (double)A) / A;
        float A1 = (float)atan2((double)(2.0f * S + R), (double)A) / A;
        float A10 = A1 - A0;
        float L10 = L1 - L0;

        /* Lipman et al. 2008 2D Green Coordinates Cauchy-Green integral */
        float p_part = -(SRT / (2.0f * PI_F)) *
            (((Q + R + S) > 1e-9f ? (2.0f * S + R) * L1 : 0.0f) - R * L0 - 4.0f * S) / (2.0f * S + 1e-9f)
            - (BA / (2.0f * PI_F)) * (A1 - A0) * 2.0f;
        out_w->psi[j] = p_part;

        float b_coef = (BA / (2.0f * PI_F)) * (L10 / (2.0f * S + 1e-9f) - A10 * (2.0f + R / (S + 1e-9f)));
        float a_coef = (BA / (2.0f * PI_F)) * (-L10 / (2.0f * S + 1e-9f) + A10 * (R / (S + 1e-9f)));
        out_w->phi[j]  += b_coef;
        out_w->phi[j1] += a_coef;
    }

    /* Partition-of-unity normalization on vertex coordinates phi */
    float phi_sum = 0.0f;
    for (int i = 0; i < n; i++) phi_sum += out_w->phi[i];
    if (fabsf(phi_sum) > 1e-6f) {
        float inv = 1.0f / phi_sum;
        for (int i = 0; i < n; i++) out_w->phi[i] *= inv;
    }
}

void warp_mesh_mvc_simd(const Cage2D *def_cage, const float *phi_table,
                        int n_pts, Vec2 *out_pts) {
    int n = def_cage->n;
    float vx[MAX_CAGE_VERTS] __attribute__((aligned(16)));
    float vy[MAX_CAGE_VERTS] __attribute__((aligned(16)));
    for (int i = 0; i < MAX_CAGE_VERTS; i++) {
        vx[i] = (i < n) ? def_cage->v[i].x : 0.0f;
        vy[i] = (i < n) ? def_cage->v[i].y : 0.0f;
    }

    for (int p = 0; p < n_pts; p++) {
        const float *phi = phi_table + p * MAX_CAGE_VERTS;
        v128_t acc_x = wasm_f32x4_splat(0.0f);
        v128_t acc_y = wasm_f32x4_splat(0.0f);
        for (int i = 0; i < MAX_CAGE_VERTS; i += 4) {
            v128_t w = wasm_v128_load(phi + i);
            acc_x = wasm_f32x4_relaxed_madd(w, wasm_v128_load(vx + i), acc_x);
            acc_y = wasm_f32x4_relaxed_madd(w, wasm_v128_load(vy + i), acc_y);
        }
        float sx[4], sy[4];
        wasm_v128_store(sx, acc_x);
        wasm_v128_store(sy, acc_y);
        out_pts[p].x = (sx[0] + sx[1]) + (sx[2] + sx[3]);
        out_pts[p].y = (sy[0] + sy[1]) + (sy[2] + sy[3]);
    }
}

void warp_mesh_green_simd(const Cage2D *rest_cage, const Cage2D *def_cage,
                          const CageWeights *w_table, int n_pts, Vec2 *out_pts) {
    int n = def_cage->n;
    float vx[MAX_CAGE_VERTS] __attribute__((aligned(16)));
    float vy[MAX_CAGE_VERTS] __attribute__((aligned(16)));
    float snx[MAX_CAGE_VERTS] __attribute__((aligned(16)));
    float sny[MAX_CAGE_VERTS] __attribute__((aligned(16)));

    for (int i = 0; i < MAX_CAGE_VERTS; i++) {
        if (i < n) {
            vx[i] = def_cage->v[i].x;
            vy[i] = def_cage->v[i].y;
            float stretch = def_cage->edge_len[i] / (rest_cage->edge_len[i] + 1e-7f);
            snx[i] = def_cage->edge_normal[i].x * stretch;
            sny[i] = def_cage->edge_normal[i].y * stretch;
        } else {
            vx[i] = vy[i] = snx[i] = sny[i] = 0.0f;
        }
    }

    for (int p = 0; p < n_pts; p++) {
        const CageWeights *cw = &w_table[p];
        v128_t acc_x = wasm_f32x4_splat(0.0f);
        v128_t acc_y = wasm_f32x4_splat(0.0f);
        for (int i = 0; i < MAX_CAGE_VERTS; i += 4) {
            v128_t vp = wasm_v128_load(cw->phi + i);
            v128_t vs = wasm_v128_load(cw->psi + i);
            acc_x = wasm_f32x4_relaxed_madd(vp, wasm_v128_load(vx + i), acc_x);
            acc_x = wasm_f32x4_relaxed_madd(vs, wasm_v128_load(snx + i), acc_x);
            acc_y = wasm_f32x4_relaxed_madd(vp, wasm_v128_load(vy + i), acc_y);
            acc_y = wasm_f32x4_relaxed_madd(vs, wasm_v128_load(sny + i), acc_y);
        }
        float sx[4], sy[4];
        wasm_v128_store(sx, acc_x);
        wasm_v128_store(sy, acc_y);
        out_pts[p].x = (sx[0] + sx[1]) + (sx[2] + sx[3]);
        out_pts[p].y = (sy[0] + sy[1]) + (sy[2] + sy[3]);
    }
}
