#include "vina.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static const float XS_RAD_OPT[XS_TYPE_COUNT] = {
    1.90f, 1.90f, 1.80f, 1.80f, 1.70f, 1.70f, 1.70f, 1.75f
};

static inline bool xs_hydro(uint8_t t) { return t == XS_C_H || t == XS_HAL; }
static inline bool xs_don(uint8_t t) { return t == XS_N_D || t == XS_O_D || t == XS_O_DA; }
static inline bool xs_acc(uint8_t t) { return t == XS_N_A || t == XS_O_A || t == XS_O_DA; }

static void normalize_quat(float q[4]) {
    float n = sqrtf(q[0]*q[0] + q[1]*q[1] + q[2]*q[2] + q[3]*q[3]);
    if (n < 1e-8f) {
        q[0] = 1.0f; q[1] = 0.0f; q[2] = 0.0f; q[3] = 0.0f;
        return;
    }
    float inv = 1.0f / n;
    q[0] *= inv; q[1] *= inv; q[2] *= inv; q[3] *= inv;
}

static void rotate_by_quat(const float q[4], float vx, float vy, float vz, float *ox, float *oy, float *oz) {
    float w = q[0], x = q[1], y = q[2], z = q[3];
    float tx = 2.0f * (y * vz - z * vy);
    float ty = 2.0f * (z * vx - x * vz);
    float tz = 2.0f * (x * vy - y * vx);
    *ox = vx + w * tx + (y * tz - z * ty);
    *oy = vy + w * ty + (z * tx - x * tz);
    *oz = vz + w * tz + (x * ty - y * tx);
}

/* Rodrigues axis-angle rotation around pivot p with unit axis u and angle phi */
static void rotate_around_axis(
    Atom3D *atoms,
    int n,
    uint64_t mask,
    const Atom3D *piv,
    float ux,
    float uy,
    float uz,
    float phi
) {
    float c = cosf(phi), s = sinf(phi), omc = 1.0f - c;
    for (int i = 0; i < n; i++) {
        if (!(mask & (1ULL << i))) continue;
        float vx = atoms[i].x - piv->x;
        float vy = atoms[i].y - piv->y;
        float vz = atoms[i].z - piv->z;
        float dot = ux * vx + uy * vy + uz * vz;
        float cx = uy * vz - uz * vy;
        float cy = uz * vx - ux * vz;
        float cz = ux * vy - uy * vx;
        atoms[i].x = piv->x + vx * c + cx * s + ux * dot * omc;
        atoms[i].y = piv->y + vy * c + cy * s + uy * dot * omc;
        atoms[i].z = piv->z + vz * c + cz * s + uz * dot * omc;
    }
}

static void build_ligand_coords(const DockingSystem *sys, const DockingPose *pose, Atom3D *out) {
    memcpy(out, sys->lig_ref, (size_t)sys->n_lig * sizeof(Atom3D));

    /* Apply rotatable bond torsions from reference frame */
    for (int r = 0; r < sys->n_rot; r++) {
        const RotatableBond *rb = &sys->rot_bonds[r];
        Atom3D p = out[rb->pivot_atom];
        Atom3D a = out[rb->axis_atom];
        float dx = a.x - p.x, dy = a.y - p.y, dz = a.z - p.z;
        float len = sqrtf(dx * dx + dy * dy + dz * dz);
        if (len > 1e-6f) {
            float inv = 1.0f / len;
            rotate_around_axis(out, sys->n_lig, rb->subtree_mask, &p, dx * inv, dy * inv, dz * inv, pose->torsions[r]);
        }
    }

    /* Apply rigid-body quaternion rotation and translation */
    for (int i = 0; i < sys->n_lig; i++) {
        float rx, ry, rz;
        rotate_by_quat(pose->quat, out[i].x, out[i].y, out[i].z, &rx, &ry, &rz);
        out[i].x = rx + pose->pos[0];
        out[i].y = ry + pose->pos[1];
        out[i].z = rz + pose->pos[2];
    }
}

static float trilinear_lookup(
    const AffinityGridBox *box,
    uint8_t xs_type,
    float x,
    float y,
    float z,
    float *gx_out,
    float *gy_out,
    float *gz_out
) {
    float inv_h = 1.0f / box->spacing;
    float fx = (x - box->origin[0]) * inv_h;
    float fy = (y - box->origin[1]) * inv_h;
    float fz = (z - box->origin[2]) * inv_h;

    /* Out-of-box soft harmonic restoring penalty */
    float pen = 0.0f, pgx = 0.0f, pgy = 0.0f, pgz = 0.0f;
    float max_x = (float)(GRID_NX - 2);
    float max_y = (float)(GRID_NY - 2);
    float max_z = (float)(GRID_NZ - 2);
    if (fx < 0.0f) { pen += 8.0f * fx * fx; pgx = 16.0f * fx * inv_h; fx = 0.0f; }
    else if (fx > max_x) { float d = fx - max_x; pen += 8.0f * d * d; pgx = 16.0f * d * inv_h; fx = max_x; }
    if (fy < 0.0f) { pen += 8.0f * fy * fy; pgy = 16.0f * fy * inv_h; fy = 0.0f; }
    else if (fy > max_y) { float d = fy - max_y; pen += 8.0f * d * d; pgy = 16.0f * d * inv_h; fy = max_y; }
    if (fz < 0.0f) { pen += 8.0f * fz * fz; pgz = 16.0f * fz * inv_h; fz = 0.0f; }
    else if (fz > max_z) { float d = fz - max_z; pen += 8.0f * d * d; pgz = 16.0f * d * inv_h; fz = max_z; }

    /* Uses nontrapping-fptoint instructions for fast bounded grid indexing */
    int ix = (int)fx;
    int iy = (int)fy;
    int iz = (int)fz;
    if (ix < 0) ix = 0;
    if (ix >= GRID_NX - 1) ix = GRID_NX - 2;
    if (iy < 0) iy = 0;
    if (iy >= GRID_NY - 1) iy = GRID_NY - 2;
    if (iz < 0) iz = 0;
    if (iz >= GRID_NZ - 1) iz = GRID_NZ - 2;

    float tx = fx - (float)ix;
    float ty = fy - (float)iy;
    float tz = fz - (float)iz;

    const float *g = box->grids[xs_type];
    int i00 = (ix * GRID_NY + iy) * GRID_NZ + iz;
    int i01 = i00 + GRID_NZ;
    int i10 = i00 + GRID_NY * GRID_NZ;
    int i11 = i10 + GRID_NZ;

    /* Relaxed-SIMD trilinear interpolation across 4 z-edge corners */
    v128_t c0 = wasm_f32x4_make(g[i00], g[i01], g[i10], g[i11]);
    v128_t c1 = wasm_f32x4_make(g[i00 + 1], g[i01 + 1], g[i10 + 1], g[i11 + 1]);
    v128_t vtz = wasm_f32x4_splat(tz);
    v128_t cz = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(c1, c0), vtz, c0);

    float zvals[4];
    wasm_v128_store(zvals, cz);
    float c00 = zvals[0], c01 = zvals[1], c10 = zvals[2], c11 = zvals[3];
    float c0_y = c00 + ty * (c01 - c00);
    float c1_y = c10 + ty * (c11 - c10);
    float val = c0_y + tx * (c1_y - c0_y);

    *gx_out = pgx + (c1_y - c0_y) * inv_h;
    *gy_out = pgy + ((c01 - c00) * (1.0f - tx) + (c11 - c10) * tx) * inv_h;
    float dz00 = g[i00 + 1] - g[i00];
    float dz01 = g[i01 + 1] - g[i01];
    float dz10 = g[i10 + 1] - g[i10];
    float dz11 = g[i11 + 1] - g[i11];
    float dz0 = dz00 + ty * (dz01 - dz00);
    float dz1 = dz10 + ty * (dz11 - dz10);
    *gz_out = pgz + (dz0 + tx * (dz1 - dz0)) * inv_h;

    return val + pen;
}

float eval_pose_energy_and_grad(
    const DockingSystem *sys,
    const AffinityGridBox *box,
    const DockingPose *pose,
    Atom3D *coords_out,
    float *grad_pos,
    float *grad_rot,
    float *grad_tors
) {
    Atom3D local_coords[MAX_LIG_ATOMS];
    Atom3D *coords = coords_out ? coords_out : local_coords;
    build_ligand_coords(sys, pose, coords);

    float fx[MAX_LIG_ATOMS] = {0}, fy[MAX_LIG_ATOMS] = {0}, fz[MAX_LIG_ATOMS] = {0};
    float e_inter = 0.0f;

    for (int i = 0; i < sys->n_lig; i++) {
        float gx, gy, gz;
        e_inter += trilinear_lookup(box, coords[i].xs_type, coords[i].x, coords[i].y, coords[i].z, &gx, &gy, &gz);
        fx[i] += gx;
        fy[i] += gy;
        fz[i] += gz;
    }

    /* Intramolecular non-bonded Vina energy + gradient */
    float e_intra = 0.0f;
    for (int i = 0; i < sys->n_lig; i++) {
        uint64_t mask = sys->nonbond_mask[i];
        if (!mask) continue;
        for (int j = i + 1; j < sys->n_lig; j++) {
            if (!(mask & (1ULL << j))) continue;
            float dx = coords[i].x - coords[j].x;
            float dy = coords[i].y - coords[j].y;
            float dz = coords[i].z - coords[j].z;
            float d2 = dx * dx + dy * dy + dz * dz;
            if (d2 > 64.0f || d2 < 1e-6f) continue;

            float dist = sqrtf(d2);
            float d = dist - (XS_RAD_OPT[coords[i].xs_type] + XS_RAD_OPT[coords[j].xs_type]);
            float g1 = expf(-4.0f * d * d);
            float g2 = expf(-0.25f * (d - 3.0f) * (d - 3.0f));
            float rep = (d < 0.0f) ? (d * d) : 0.0f;
            float e_pair = VINA_W_GAUSS1 * g1 + VINA_W_GAUSS2 * g2 + VINA_W_REPULSION * rep;

            float de_dd = VINA_W_GAUSS1 * (-8.0f * d) * g1
                        + VINA_W_GAUSS2 * (-0.5f * (d - 3.0f)) * g2
                        + ((d < 0.0f) ? (2.0f * VINA_W_REPULSION * d) : 0.0f);

            if (xs_hydro(coords[i].xs_type) && xs_hydro(coords[j].xs_type)) {
                float h = (d >= 1.5f) ? 0.0f : ((d <= 0.5f) ? 1.0f : (1.5f - d));
                e_pair += VINA_W_HYDROPHOBIC * h;
                if (d > 0.5f && d < 1.5f) de_dd -= VINA_W_HYDROPHOBIC;
            }
            if ((xs_don(coords[i].xs_type) && xs_acc(coords[j].xs_type)) ||
                (xs_acc(coords[i].xs_type) && xs_don(coords[j].xs_type))) {
                float hb = (d >= 0.0f) ? 0.0f : ((d <= -0.7f) ? 1.0f : (-d / 0.7f));
                e_pair += VINA_W_HBOND * hb;
                if (d > -0.7f && d < 0.0f) de_dd -= VINA_W_HBOND / 0.7f;
            }

            e_intra += e_pair;
            float scale = de_dd / dist;
            fx[i] += scale * dx; fy[i] += scale * dy; fz[i] += scale * dz;
            fx[j] -= scale * dx; fy[j] -= scale * dy; fz[j] -= scale * dz;
        }
    }

    float inv_rot_pen = 1.0f / (1.0f + VINA_W_ROT * (float)sys->n_rot);
    float total_dg = (e_inter + e_intra) * inv_rot_pen;

    if (grad_pos && grad_rot && grad_tors) {
        float gp0 = 0.0f, gp1 = 0.0f, gp2 = 0.0f;
        float gr0 = 0.0f, gr1 = 0.0f, gr2 = 0.0f;
        for (int i = 0; i < sys->n_lig; i++) {
            gp0 += fx[i]; gp1 += fy[i]; gp2 += fz[i];
            float rx = coords[i].x - pose->pos[0];
            float ry = coords[i].y - pose->pos[1];
            float rz = coords[i].z - pose->pos[2];
            gr0 += ry * fz[i] - rz * fy[i];
            gr1 += rz * fx[i] - rx * fz[i];
            gr2 += rx * fy[i] - ry * fx[i];
        }
        grad_pos[0] = gp0 * inv_rot_pen;
        grad_pos[1] = gp1 * inv_rot_pen;
        grad_pos[2] = gp2 * inv_rot_pen;
        grad_rot[0] = gr0 * inv_rot_pen;
        grad_rot[1] = gr1 * inv_rot_pen;
        grad_rot[2] = gr2 * inv_rot_pen;

        for (int r = 0; r < sys->n_rot; r++) {
            const RotatableBond *rb = &sys->rot_bonds[r];
            Atom3D piv = coords[rb->pivot_atom];
            Atom3D ax  = coords[rb->axis_atom];
            float ux = ax.x - piv.x, uy = ax.y - piv.y, uz = ax.z - piv.z;
            float ulen = sqrtf(ux * ux + uy * uy + uz * uz);
            float gt = 0.0f;
            if (ulen > 1e-6f) {
                float invu = 1.0f / ulen;
                ux *= invu; uy *= invu; uz *= invu;
                for (int i = 0; i < sys->n_lig; i++) {
                    if (!(rb->subtree_mask & (1ULL << i))) continue;
                    float rx = coords[i].x - piv.x;
                    float ry = coords[i].y - piv.y;
                    float rz = coords[i].z - piv.z;
                    float tx = uy * rz - uz * ry;
                    float ty = uz * rx - ux * rz;
                    float tz = ux * ry - uy * rx;
                    gt += tx * fx[i] + ty * fy[i] + tz * fz[i];
                }
            }
            grad_tors[r] = gt * inv_rot_pen;
        }
    }

    return total_dg;
}

static void local_minimize_pose(const DockingSystem *sys, const AffinityGridBox *box, DockingPose *pose) {
    float gp[3], gr[3], gt[MAX_ROT_BONDS];
    float cur_e = eval_pose_energy_and_grad(sys, box, pose, NULL, gp, gr, gt);
    float step = 0.08f;

    for (int it = 0; it < 28; it++) {
        DockingPose cand = *pose;
        float gnorm = gp[0]*gp[0] + gp[1]*gp[1] + gp[2]*gp[2] + gr[0]*gr[0] + gr[1]*gr[1] + gr[2]*gr[2];
        for (int r = 0; r < sys->n_rot; r++) gnorm += gt[r] * gt[r];
        if (gnorm < 1e-5f) break;
        float inv_g = 1.0f / sqrtf(gnorm);

        cand.pos[0] -= step * gp[0] * inv_g;
        cand.pos[1] -= step * gp[1] * inv_g;
        cand.pos[2] -= step * gp[2] * inv_g;

        /* Apply small axis-angle quaternion update */
        float ang = step * 0.6f * sqrtf(gr[0]*gr[0] + gr[1]*gr[1] + gr[2]*gr[2]) * inv_g;
        if (ang > 1e-6f) {
            float rn = 1.0f / sqrtf(gr[0]*gr[0] + gr[1]*gr[1] + gr[2]*gr[2]);
            float s = sinf(-0.5f * ang);
            float dq[4] = { cosf(0.5f * ang), s * gr[0] * rn, s * gr[1] * rn, s * gr[2] * rn };
            float q[4] = { pose->quat[0], pose->quat[1], pose->quat[2], pose->quat[3] };
            cand.quat[0] = dq[0]*q[0] - dq[1]*q[1] - dq[2]*q[2] - dq[3]*q[3];
            cand.quat[1] = dq[0]*q[1] + dq[1]*q[0] + dq[2]*q[3] - dq[3]*q[2];
            cand.quat[2] = dq[0]*q[2] - dq[1]*q[3] + dq[2]*q[0] + dq[3]*q[1];
            cand.quat[3] = dq[0]*q[3] + dq[1]*q[2] - dq[2]*q[1] + dq[3]*q[0];
            normalize_quat(cand.quat);
        }

        for (int r = 0; r < sys->n_rot; r++) {
            cand.torsions[r] -= step * 1.4f * gt[r] * inv_g;
        }

        float ngp[3], ngr[3], ngt[MAX_ROT_BONDS];
        float next_e = eval_pose_energy_and_grad(sys, box, &cand, NULL, ngp, ngr, ngt);
        if (next_e < cur_e) {
            *pose = cand;
            cur_e = next_e;
            memcpy(gp, ngp, sizeof(gp));
            memcpy(gr, ngr, sizeof(gr));
            memcpy(gt, ngt, sizeof(gt));
            float next_step = step * 1.15f;
            step = (next_step < 0.25f) ? next_step : 0.25f;
        } else {
            step *= 0.5f;
            if (step < 1e-4f) break;
        }
    }

    pose->delta_g = cur_e;
}

static inline float rand_f32(uint64_t *rng) {
    return (float)(glorp_splitmix64(rng) >> 40) / 16777215.0f;
}

static float compute_pose_rmsd(const DockingSystem *sys, const Atom3D *a, const Atom3D *b) {
    float s = 0.0f;
    for (int i = 0; i < sys->n_lig; i++) {
        float dx = a[i].x - b[i].x;
        float dy = a[i].y - b[i].y;
        float dz = a[i].z - b[i].z;
        s += dx * dx + dy * dy + dz * dz;
    }
    return sqrtf(s / (float)sys->n_lig);
}

int run_vina_docking_mc(
    const DockingSystem *sys,
    const AffinityGridBox *box,
    DockingPose *top_poses,
    int max_top,
    uint64_t *rng
) {
    const int n_walkers = 12;
    const int mc_steps = 16;
    DockingPose pool[24];
    int n_pool = 0;

    for (int w = 0; w < n_walkers; w++) {
        DockingPose cur;
        memset(&cur, 0, sizeof(cur));
        cur.pos[0] = (rand_f32(rng) - 0.5f) * 3.0f;
        cur.pos[1] = (rand_f32(rng) - 0.5f) * 3.0f;
        cur.pos[2] = (rand_f32(rng) - 0.5f) * 3.0f;
        cur.quat[0] = (w == 0) ? 1.0f : (rand_f32(rng) - 0.5f);
        cur.quat[1] = (w == 0) ? 0.0f : (rand_f32(rng) - 0.5f);
        cur.quat[2] = (w == 0) ? 0.0f : (rand_f32(rng) - 0.5f);
        cur.quat[3] = (w == 0) ? 0.0f : (rand_f32(rng) - 0.5f);
        normalize_quat(cur.quat);
        for (int r = 0; r < sys->n_rot; r++) {
            cur.torsions[r] = (w == 0) ? 0.0f : ((rand_f32(rng) - 0.5f) * 6.2831853f);
        }
        local_minimize_pose(sys, box, &cur);
        DockingPose best_w = cur;

        for (int s = 0; s < mc_steps; s++) {
            DockingPose trial = cur;
            trial.pos[0] += (rand_f32(rng) - 0.5f) * 1.4f;
            trial.pos[1] += (rand_f32(rng) - 0.5f) * 1.4f;
            trial.pos[2] += (rand_f32(rng) - 0.5f) * 1.4f;
            trial.quat[0] += (rand_f32(rng) - 0.5f) * 0.45f;
            trial.quat[1] += (rand_f32(rng) - 0.5f) * 0.45f;
            trial.quat[2] += (rand_f32(rng) - 0.5f) * 0.45f;
            trial.quat[3] += (rand_f32(rng) - 0.5f) * 0.45f;
            normalize_quat(trial.quat);
            int tr = (int)(glorp_splitmix64(rng) % (uint64_t)sys->n_rot);
            trial.torsions[tr] += (rand_f32(rng) - 0.5f) * 2.2f;

            local_minimize_pose(sys, box, &trial);
            float dE = trial.delta_g - cur.delta_g;
            if (dE < 0.0f || rand_f32(rng) < expf(-dE / 1.2f)) {
                cur = trial;
                if (trial.delta_g < best_w.delta_g) best_w = trial;
            }
        }
        if (n_pool < 24) pool[n_pool++] = best_w;
    }

    /* Sort poses by delta_g ascending */
    for (int i = 1; i < n_pool; i++) {
        DockingPose key = pool[i];
        int j = i - 1;
        while (j >= 0 && pool[j].delta_g > key.delta_g) {
            pool[j + 1] = pool[j];
            j--;
        }
        pool[j + 1] = key;
    }

    Atom3D best_coords[MAX_LIG_ATOMS];
    build_ligand_coords(sys, &pool[0], best_coords);

    int out_cnt = (n_pool < max_top) ? n_pool : max_top;
    for (int i = 0; i < out_cnt; i++) {
        Atom3D ci[MAX_LIG_ATOMS];
        build_ligand_coords(sys, &pool[i], ci);
        pool[i].rmsd_from_best = compute_pose_rmsd(sys, best_coords, ci);
        top_poses[i] = pool[i];
    }
    return out_cnt;
}
