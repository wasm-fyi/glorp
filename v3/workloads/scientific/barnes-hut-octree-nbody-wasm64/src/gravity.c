#include "sim.h"

static inline float hsum_f32x4(v128_t v) {
    return wasm_f32x4_extract_lane(v, 0)
         + wasm_f32x4_extract_lane(v, 1)
         + wasm_f32x4_extract_lane(v, 2)
         + wasm_f32x4_extract_lane(v, 3);
}

/* Evaluate gravitational acceleration & potential on all particles via Barnes-Hut
   octree traversal with second-order quadrupole multipole expansion and SIMD128 leaf kernels. */
void sim_compute_gravity_bh(ParticleSystem *ps, const Octree *tree,
                            uint64_t *out_quad_evals, uint64_t *out_leaf_evals) {
    int32_t n = ps->n;
    const OctreeNode *nodes = tree->nodes;
    uint64_t quad_evals = 0;
    uint64_t leaf_evals = 0;

    v128_t v_eps2 = wasm_f32x4_splat(SOFT_EPS2);
    v128_t v_one  = wasm_f32x4_splat(1.0f);
    v128_t v_zero = wasm_f32x4_splat(0.0f);
    v128_t v_tiny = wasm_f32x4_splat(1e-10f);

    int32_t stack[128];

    for (int32_t i = 0; i < n; i++) {
        float pix = ps->px[i];
        float piy = ps->py[i];
        float piz = ps->pz[i];

        v128_t v_pix = wasm_f32x4_splat(pix);
        v128_t v_piy = wasm_f32x4_splat(piy);
        v128_t v_piz = wasm_f32x4_splat(piz);

        float ax = 0.0f, ay = 0.0f, az = 0.0f, pot = 0.0f;
        v128_t v_ax  = v_zero;
        v128_t v_ay  = v_zero;
        v128_t v_az  = v_zero;
        v128_t v_pot = v_zero;

        int32_t sp = 0;
        stack[sp++] = 0;

        while (sp > 0) {
            const OctreeNode *nd = &nodes[stack[--sp]];
            if (nd->mass <= 0.0f) continue;

            if (nd->is_leaf) {
                int32_t j = nd->start;
                int32_t end = j + nd->count;
                leaf_evals += (uint64_t)nd->count;

                /* 4-particle SIMD128 direct leaf gravity kernel */
                while (j + 4 <= end) {
                    v128_t dx = wasm_f32x4_sub(wasm_v128_load(ps->px + j), v_pix);
                    v128_t dy = wasm_f32x4_sub(wasm_v128_load(ps->py + j), v_piy);
                    v128_t dz = wasm_f32x4_sub(wasm_v128_load(ps->pz + j), v_piz);
                    v128_t mj = wasm_v128_load(ps->mass + j);

                    v128_t r2 = wasm_f32x4_add(
                        wasm_f32x4_add(wasm_f32x4_mul(dx, dx), wasm_f32x4_mul(dy, dy)),
                        wasm_f32x4_mul(dz, dz)
                    );
                    /* Mask out self-interaction (r2 == 0) */
                    v128_t non_self = wasm_f32x4_gt(r2, v_tiny);
                    v128_t m_eff = wasm_v128_and(mj, non_self);

                    v128_t r2s = wasm_f32x4_add(r2, v_eps2);
                    v128_t inv_r = wasm_f32x4_div(v_one, wasm_f32x4_sqrt(r2s));
                    v128_t inv_r3 = wasm_f32x4_mul(inv_r, wasm_f32x4_div(v_one, r2s));
                    v128_t coeff = wasm_f32x4_mul(m_eff, inv_r3);

                    v_ax  = wasm_f32x4_add(v_ax,  wasm_f32x4_mul(dx, coeff));
                    v_ay  = wasm_f32x4_add(v_ay,  wasm_f32x4_mul(dy, coeff));
                    v_az  = wasm_f32x4_add(v_az,  wasm_f32x4_mul(dz, coeff));
                    v_pot = wasm_f32x4_sub(v_pot, wasm_f32x4_mul(m_eff, inv_r));
                    j += 4;
                }

                /* Scalar tail for remaining < 4 leaf particles */
                while (j < end) {
                    if (j != i) {
                        float dx = ps->px[j] - pix;
                        float dy = ps->py[j] - piy;
                        float dz = ps->pz[j] - piz;
                        float r2s = dx * dx + dy * dy + dz * dz + SOFT_EPS2;
                        float inv_r = 1.0f / sim_sqrtf(r2s);
                        float inv_r3 = inv_r / r2s;
                        float m = ps->mass[j];
                        float coeff = m * inv_r3;
                        ax += dx * coeff;
                        ay += dy * coeff;
                        az += dz * coeff;
                        pot -= m * inv_r;
                    }
                    j++;
                }
            } else {
                float rx = nd->com_x - pix;
                float ry = nd->com_y - piy;
                float rz = nd->com_z - piz;
                float d2 = rx * rx + ry * ry + rz * rz;
                float s2 = nd->size * nd->size;

                if (s2 < BH_THETA2 * d2) {
                    /* Monopole + second-order symmetric traceless quadrupole expansion */
                    quad_evals++;
                    float r2s = d2 + SOFT_EPS2;
                    float inv_r = 1.0f / sim_sqrtf(r2s);
                    float inv_r2 = 1.0f / r2s;
                    float inv_r3 = inv_r * inv_r2;
                    float inv_r5 = inv_r3 * inv_r2;
                    float inv_r7 = inv_r5 * inv_r2;

                    /* Monopole force & potential */
                    float m = nd->mass;
                    float mono = m * inv_r3;
                    ax += rx * mono;
                    ay += ry * mono;
                    az += rz * mono;
                    pot -= m * inv_r;

                    /* Quadrupole: q_r = Q * r, r_q_r = r^T * Q * r */
                    float qrx = nd->qxx * rx + nd->qxy * ry + nd->qxz * rz;
                    float qry = nd->qxy * rx + nd->qyy * ry + nd->qyz * rz;
                    float qrz = nd->qxz * rx + nd->qyz * ry + nd->qzz * rz;
                    float rqr = rx * qrx + ry * qry + rz * qrz;

                    float q_rad = 2.5f * rqr * inv_r7;
                    ax += q_rad * rx - qrx * inv_r5;
                    ay += q_rad * ry - qry * inv_r5;
                    az += q_rad * rz - qrz * inv_r5;
                    pot -= 0.5f * rqr * inv_r5;
                } else {
                    for (int o = 0; o < 8; o++) {
                        int32_t cidx = nd->child[o];
                        if (cidx >= 0) {
                            stack[sp++] = cidx;
                        }
                    }
                }
            }
        }

        ps->ax[i]  = GRAV_G * (ax + hsum_f32x4(v_ax));
        ps->ay[i]  = GRAV_G * (ay + hsum_f32x4(v_ay));
        ps->az[i]  = GRAV_G * (az + hsum_f32x4(v_az));
        ps->pot[i] = GRAV_G * (pot + hsum_f32x4(v_pot));
    }

    *out_quad_evals += quad_evals;
    *out_leaf_evals += leaf_evals;
}

/* Verify Barnes-Hut quadrupole accelerations against exact O(N) direct summation on strided probes. */
double sim_verify_direct_accuracy(const ParticleSystem *ps, int32_t stride) {
    double err2_sum = 0.0;
    double ref2_sum = 0.0;

    for (int32_t i = 0; i < ps->n; i += stride) {
        double pix = (double)ps->px[i];
        double piy = (double)ps->py[i];
        double piz = (double)ps->pz[i];
        double eax = 0.0, eay = 0.0, eaz = 0.0;

        for (int32_t j = 0; j < ps->n; j++) {
            if (j == i) continue;
            double dx = (double)ps->px[j] - pix;
            double dy = (double)ps->py[j] - piy;
            double dz = (double)ps->pz[j] - piz;
            double r2s = dx * dx + dy * dy + dz * dz + (double)SOFT_EPS2;
            double inv_r = 1.0 / sim_sqrtd(r2s);
            double coeff = (double)ps->mass[j] * inv_r / r2s;
            eax += dx * coeff;
            eay += dy * coeff;
            eaz += dz * coeff;
        }
        eax *= (double)GRAV_G;
        eay *= (double)GRAV_G;
        eaz *= (double)GRAV_G;

        double dax = (double)ps->ax[i] - eax;
        double day = (double)ps->ay[i] - eay;
        double daz = (double)ps->az[i] - eaz;
        err2_sum += dax * dax + day * day + daz * daz;
        ref2_sum += eax * eax + eay * eay + eaz * eaz;
    }

    if (ref2_sum <= 1e-12) return 1.0;
    return sim_sqrtd(err2_sum / ref2_sum);
}
