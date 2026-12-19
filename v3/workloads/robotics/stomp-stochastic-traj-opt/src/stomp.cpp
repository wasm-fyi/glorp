#include "stomp.hpp"
#include "glorp_shim.h"

namespace stomp {

static float normal_sample(uint64_t *rng) {
    float acc = 0.0f;
    for (int i = 0; i < 12; i++) {
        acc += (float)(glorp_splitmix64(rng) >> 40) * (1.0f / 16777216.0f);
    }
    return acc - 6.0f;
}

/* Build finite-difference acceleration precision R = A^T A, its inverse R_inv,
 * projection matrix M (scaled R_inv), and Cholesky covariance factor L_cov (L_cov L_cov^T = R_inv) */
static void build_stomp_matrices(float *R, float *R_inv, float *M_proj, float *L_cov) {
    const int32_t n = N_WP;
    for (int32_t i = 0; i < n * n; i++) R[i] = 0.0f;

    /* Second-order finite difference matrix A (n+2 rows x n cols): [1, -2, 1] */
    for (int32_t r = 0; r < n + 2; r++) {
        for (int32_t c0 = r - 2; c0 <= r; c0++) {
            if (c0 < 0 || c0 >= n) continue;
            float w0 = (c0 == r - 1) ? -2.0f : 1.0f;
            for (int32_t c1 = r - 2; c1 <= r; c1++) {
                if (c1 < 0 || c1 >= n) continue;
                float w1 = (c1 == r - 1) ? -2.0f : 1.0f;
                R[c0 * n + c1] += w0 * w1;
            }
        }
    }
    for (int32_t i = 0; i < n; i++) R[i * n + i] += 1e-3f;

    /* Cholesky factorization R = L_r * L_r^T */
    float *L_r = (float *)glorp_calloc((size_t)(n * n), sizeof(float));
    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = 0; j <= i; j++) {
            double s = (double)R[i * n + j];
            for (int32_t k = 0; k < j; k++) {
                s -= (double)L_r[i * n + k] * (double)L_r[j * n + k];
            }
            if (i == j) {
                L_r[i * n + j] = (float)sqrt(s > 1e-9 ? s : 1e-9);
            } else {
                L_r[i * n + j] = (float)(s / (double)L_r[j * n + j]);
            }
        }
    }

    /* Invert R by solving L_r * L_r^T * col = e_j */
    float *tmp = (float *)glorp_malloc((size_t)n * sizeof(float));
    for (int32_t j = 0; j < n; j++) {
        for (int32_t i = 0; i < n; i++) {
            double s = (i == j) ? 1.0 : 0.0;
            for (int32_t k = 0; k < i; k++) s -= (double)L_r[i * n + k] * (double)tmp[k];
            tmp[i] = (float)(s / (double)L_r[i * n + i]);
        }
        for (int32_t i = n - 1; i >= 0; i--) {
            double s = (double)tmp[i];
            for (int32_t k = i + 1; k < n; k++) s -= (double)L_r[k * n + i] * (double)R_inv[k * n + j];
            R_inv[i * n + j] = (float)(s / (double)L_r[i * n + i]);
        }
    }

    /* Projection matrix M: scale columns of R_inv so max entry in each column is 1/(N*0.25) */
    for (int32_t j = 0; j < n; j++) {
        float max_v = 1e-9f;
        for (int32_t i = 0; i < n; i++) {
            float av = fabsf(R_inv[i * n + j]);
            if (av > max_v) max_v = av;
        }
        float scale = 1.0f / ((float)n * max_v);
        for (int32_t i = 0; i < n; i++) {
            M_proj[i * n + j] = R_inv[i * n + j] * scale;
        }
    }

    /* Cholesky of covariance Sigma = R_inv -> L_cov */
    for (int32_t i = 0; i < n * n; i++) L_cov[i] = 0.0f;
    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = 0; j <= i; j++) {
            double s = (double)R_inv[i * n + j];
            for (int32_t k = 0; k < j; k++) {
                s -= (double)L_cov[i * n + k] * (double)L_cov[j * n + k];
            }
            if (i == j) {
                L_cov[i * n + j] = (float)sqrt(s > 1e-12 ? s : 1e-12);
            } else {
                L_cov[i * n + j] = (float)(s / (double)L_cov[j * n + j]);
            }
        }
    }

    glorp_free(L_r);
    glorp_free(tmp);
}

static float evaluate_waypoint_cost(
    const EdtGrid &edt, const float q[DOF], const float q_prev[DOF], const float q_goal[DOF],
    float *min_clr_io)
{
    static constexpr float link_len[6] = {0.32f, 0.42f, 0.36f, 0.22f, 0.16f, 0.12f};
    static constexpr float link_rad[6] = {0.07f, 0.06f, 0.05f, 0.045f, 0.04f, 0.035f};

    float yaw = q[0];
    float pitch = q[1];
    float px = 0.0f, py = 0.0f, pz = link_len[0];
    float obs_cost = 0.0f;

    /* Forward kinematics sphere-body clearance check along links */
    for (int l = 1; l < 6; l++) {
        if (l == 2) pitch += q[2];
        else if (l == 3) { pitch += q[3]; yaw += 0.35f * q[4]; }
        else if (l == 4) { pitch += 0.5f * q[4]; yaw += 0.4f * q[5]; }
        else if (l == 5) { pitch += 0.35f * q[5]; }

        float sp = sinf(pitch), cp = cosf(pitch);
        float cy = cosf(yaw), sy = sinf(yaw);
        float dx = sp * cy * link_len[l];
        float dy = sp * sy * link_len[l];
        float dz = cp * link_len[l];

        for (int s = 1; s <= 2; s++) {
            float t = (float)s * 0.5f;
            float sx = px + t * dx;
            float sy_w = py + t * dy;
            float sz = pz + t * dz;
            float clr = sample_edt_clearance(edt, sx, sy_w, sz) - link_rad[l];
            if (clr < *min_clr_io) *min_clr_io = clr;
            float pen = 0.10f - clr;
            if (pen > 0.0f) {
                obs_cost += pen * pen * 60.0f + pen * 8.0f;
            }
        }
        px += dx; py += dy; pz += dz;
    }

    /* Non-differentiable joint limit penalty + control velocity cost */
    float lim_cost = 0.0f;
    float vel_cost = 0.0f;
    for (int d = 0; d < DOF; d++) {
        float dq = q[d] - q_prev[d];
        vel_cost += dq * dq * 2.5f;
        float av = fabsf(q[d]);
        if (av > 2.6f) lim_cost += (av - 2.6f) * 25.0f;
        /* Subtle goal-orientation grasp alignment preference */
        float gerr = fabsf(q[d] - q_goal[d]);
        if (gerr > 2.8f) lim_cost += (gerr - 2.8f) * 0.5f;
    }

    return obs_cost + lim_cost + vel_cost;
}

static float evaluate_trajectory_costs(
    const EdtGrid &edt, const float *theta, const float *R,
    const float q_start[DOF], const float q_goal[DOF],
    float *wp_costs, float *min_clr_out)
{
    float min_clr = 1e6f;
    float total = 0.0f;
    for (int32_t t = 0; t < N_WP; t++) {
        const float *q = &theta[t * DOF];
        const float *qp = (t == 0) ? q_start : &theta[(t - 1) * DOF];
        float c = evaluate_waypoint_cost(edt, q, qp, q_goal, &min_clr);
        wp_costs[t] = c;
        total += c;
    }

    /* Add smoothness cost 0.5 * sum_d theta_d^T R theta_d */
    float smooth = 0.0f;
    for (int32_t d = 0; d < DOF; d++) {
        for (int32_t i = 0; i < N_WP; i++) {
            float r_th = 0.0f;
            const float *Ri = &R[i * N_WP];
            for (int32_t j = 0; j < N_WP; j++) {
                r_th += Ri[j] * theta[j * DOF + d];
            }
            smooth += 0.08f * theta[i * DOF + d] * r_th;
        }
    }

    if (min_clr_out) *min_clr_out = min_clr;
    return total + smooth;
}

StompResult run_stomp_optimization(
    const EdtGrid &edt,
    const float q_start[DOF],
    const float q_goal[DOF],
    uint64_t seed)
{
    StompResult res{};
    float *R = (float *)glorp_malloc((size_t)(N_WP * N_WP) * sizeof(float));
    float *R_inv = (float *)glorp_malloc((size_t)(N_WP * N_WP) * sizeof(float));
    float *M_proj = (float *)glorp_malloc((size_t)(N_WP * N_WP) * sizeof(float));
    float *L_cov = (float *)glorp_malloc((size_t)(N_WP * N_WP) * sizeof(float));
    build_stomp_matrices(R, R_inv, M_proj, L_cov);

    float *theta = (float *)glorp_malloc((size_t)(N_WP * DOF) * sizeof(float));
    for (int32_t t = 0; t < N_WP; t++) {
        float alpha = (float)(t + 1) / (float)(N_WP + 1);
        for (int32_t d = 0; d < DOF; d++) {
            theta[t * DOF + d] = q_start[d] + alpha * (q_goal[d] - q_start[d]);
        }
    }

    float *wp_costs = (float *)glorp_malloc((size_t)N_WP * sizeof(float));
    float dummy_clr = 0.0f;
    res.init_cost = evaluate_trajectory_costs(edt, theta, R, q_start, q_goal, wp_costs, &dummy_clr);

    float *eps_all = (float *)glorp_malloc((size_t)(K_ROLLOUTS * N_WP * DOF) * sizeof(float));
    float *rollout_costs = (float *)glorp_malloc((size_t)(K_ROLLOUTS * N_WP) * sizeof(float));
    float *probs = (float *)glorp_malloc((size_t)(K_ROLLOUTS * N_WP) * sizeof(float));
    float *cand_theta = (float *)glorp_malloc((size_t)(N_WP * DOF) * sizeof(float));
    float *z_vec = (float *)glorp_malloc((size_t)N_WP * sizeof(float));
    float *dtheta = (float *)glorp_malloc((size_t)(N_WP * DOF) * sizeof(float));
    float *raw_dtheta = (float *)glorp_malloc((size_t)(N_WP * DOF) * sizeof(float));

    uint64_t rng = seed;
    uint64_t audit = 0;
    float noise_std = 0.42f;
    const float h_exp = 10.0f;

    for (int32_t iter = 0; iter < N_ITERS; iter++) {
        /* Sample K noisy rollouts using correlated Cholesky covariance L_cov */
        for (int32_t k = 0; k < K_ROLLOUTS; k++) {
            float *eps_k = &eps_all[k * N_WP * DOF];
            for (int32_t d = 0; d < DOF; d++) {
                for (int32_t i = 0; i < N_WP; i++) z_vec[i] = normal_sample(&rng) * noise_std;
                for (int32_t i = 0; i < N_WP; i++) {
                    double acc = 0.0;
                    const float *Li = &L_cov[i * N_WP];
                    for (int32_t j = 0; j <= i; j++) {
                        acc += (double)Li[j] * (double)z_vec[j];
                    }
                    eps_k[i * DOF + d] = (float)acc;
                }
            }

            /* Form noisy candidate trajectory theta + eps_k using relaxed-SIMD */
            int32_t total_f = N_WP * DOF;
            int32_t i = 0;
            for (; i + 4 <= total_f; i += 4) {
                v128_t vt = wasm_v128_load(&theta[i]);
                v128_t ve = wasm_v128_load(&eps_k[i]);
                wasm_v128_store(&cand_theta[i], wasm_f32x4_add(vt, ve));
            }
            for (; i < total_f; i++) cand_theta[i] = theta[i] + eps_k[i];

            evaluate_trajectory_costs(edt, cand_theta, R, q_start, q_goal,
                                      &rollout_costs[k * N_WP], &dummy_clr);
        }

        audit ^= stomp_hinted_rollout_audit(rollout_costs, K_ROLLOUTS, N_WP);

        /* Compute per-waypoint STOMP probability weights P_{k,t} */
        for (int32_t t = 0; t < N_WP; t++) {
            float min_s = 1e30f;
            float max_s = -1e30f;
            for (int32_t k = 0; k < K_ROLLOUTS; k++) {
                float s = rollout_costs[k * N_WP + t];
                if (s < min_s) min_s = s;
                if (s > max_s) max_s = s;
            }
            float denom = max_s - min_s;
            if (denom < 1e-6f) denom = 1e-6f;
            float p_sum = 0.0f;
            for (int32_t k = 0; k < K_ROLLOUTS; k++) {
                float s = rollout_costs[k * N_WP + t];
                float e = expf(-h_exp * (s - min_s) / denom);
                probs[k * N_WP + t] = e;
                p_sum += e;
            }
            float inv_sum = 1.0f / (p_sum > 1e-12f ? p_sum : 1e-12f);
            for (int32_t k = 0; k < K_ROLLOUTS; k++) {
                probs[k * N_WP + t] *= inv_sum;
            }
        }

        /* Probability-weighted noise average + projection dtheta = M * raw_dtheta */
        for (int32_t i = 0; i < N_WP * DOF; i++) raw_dtheta[i] = 0.0f;
        for (int32_t k = 0; k < K_ROLLOUTS; k++) {
            const float *eps_k = &eps_all[k * N_WP * DOF];
            for (int32_t t = 0; t < N_WP; t++) {
                float pk = probs[k * N_WP + t];
                v128_t vp = wasm_f32x4_splat(pk);
                v128_t ve0 = wasm_v128_load(&eps_k[t * DOF]);
                v128_t vr0 = wasm_v128_load(&raw_dtheta[t * DOF]);
                wasm_v128_store(&raw_dtheta[t * DOF], wasm_f32x4_relaxed_madd(vp, ve0, vr0));
                raw_dtheta[t * DOF + 4] += pk * eps_k[t * DOF + 4];
                raw_dtheta[t * DOF + 5] += pk * eps_k[t * DOF + 5];
            }
        }

        for (int32_t d = 0; d < DOF; d++) {
            for (int32_t i = 0; i < N_WP; i++) {
                float acc = 0.0f;
                const float *Mi = &M_proj[i * N_WP];
                for (int32_t j = 0; j < N_WP; j++) {
                    acc += Mi[j] * raw_dtheta[j * DOF + d];
                }
                dtheta[i * DOF + d] = acc;
            }
        }

        for (int32_t i = 0; i < N_WP * DOF; i++) {
            theta[i] += dtheta[i];
        }
        noise_std *= 0.94f;
    }

    res.final_cost = evaluate_trajectory_costs(edt, theta, R, q_start, q_goal, wp_costs, &res.min_clearance);
    res.audit_digest = audit;
    for (int32_t i = 0; i < N_WP * DOF; i++) res.traj[i] = theta[i];

    glorp_free(R);
    glorp_free(R_inv);
    glorp_free(M_proj);
    glorp_free(L_cov);
    glorp_free(theta);
    glorp_free(wp_costs);
    glorp_free(eps_all);
    glorp_free(rollout_costs);
    glorp_free(probs);
    glorp_free(cand_theta);
    glorp_free(z_vec);
    glorp_free(dtheta);
    glorp_free(raw_dtheta);
    return res;
}

} // namespace stomp
