#include "nested_sampler.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace ns {

struct DeadSample {
    double u[MAX_DIM];
    double log_l;
    double log_w;
};

// Constrained 1D-direction Neal stepping-out slice sampling + random-walk MCMC fallback
// starting from a surviving live point above log_l_star.
static bool constrained_slice_mcmc_replace(
    const BayesianProblem& prob,
    const MultiEllipsoidPool& pool,
    int n_live,
    const double* live_u,
    const double* live_logl,
    int worst_idx,
    double log_l_star,
    Rng& rng,
    double* out_u,
    double& out_logl,
    int& eval_count
) {
    const int d = prob.dim;
    // Pick a surviving live point uniformly
    int seed_idx = rng.uniform_int(n_live - 1);
    if (seed_idx >= worst_idx) seed_idx++;

    double cur_u[MAX_DIM];
    for (int j = 0; j < d; j++) cur_u[j] = live_u[seed_idx * d + j];
    double cur_ll = live_logl[seed_idx];

    // Pick local ellipsoid covariance Cholesky for preconditioned proposals if available
    const Ellipsoid* local_ell = nullptr;
    for (int e = 0; e < pool.num_ellipsoids; e++) {
        if (pool.ellipsoids[e].contains(cur_u)) {
            local_ell = &pool.ellipsoids[e];
            break;
        }
    }

    bool moved = false;
    const int steps = 10;
    for (int step = 0; step < steps; step++) {
        // Choose random preconditioned direction
        double dir[MAX_DIM];
        if (local_ell) {
            double z[MAX_DIM];
            for (int j = 0; j < d; j++) z[j] = rng.normal01();
            cholesky_mul_vec(d, local_ell->L, z, dir);
        } else {
            for (int j = 0; j < d; j++) dir[j] = rng.normal01();
        }
        double norm2 = 0.0;
        for (int j = 0; j < d; j++) norm2 += dir[j] * dir[j];
        if (norm2 < 1e-24) continue;
        double inv_n = 1.0 / sqrt(norm2);
        for (int j = 0; j < d; j++) dir[j] *= inv_n;

        // Neal's slice interval along cur_u + t * dir inside [0, 1]^d
        double t_min = -1.0, t_max = 1.0;
        for (int j = 0; j < d; j++) {
            if (fabs(dir[j]) > 1e-12) {
                double a = (0.0 - cur_u[j]) / dir[j];
                double b = (1.0 - cur_u[j]) / dir[j];
                if (a > b) { double tmp = a; a = b; b = tmp; }
                if (a > t_min) t_min = a;
                if (b < t_max) t_max = b;
            }
        }
        if (t_min >= t_max) continue;

        double L_b = t_min, R_b = t_max;
        double cand_u[MAX_DIM];
        for (int shrink = 0; shrink < 16; shrink++) {
            double t = L_b + rng.uniform01() * (R_b - L_b);
            bool in_box = true;
            for (int j = 0; j < d; j++) {
                cand_u[j] = cur_u[j] + t * dir[j];
                if (cand_u[j] < 0.0 || cand_u[j] > 1.0) { in_box = false; break; }
            }
            if (!in_box) {
                if (t < 0.0) L_b = t; else R_b = t;
                continue;
            }
            double cand_ll = eval_log_likelihood(prob, cand_u);
            eval_count++;
            if (cand_ll > log_l_star) {
                for (int j = 0; j < d; j++) cur_u[j] = cand_u[j];
                cur_ll = cand_ll;
                moved = true;
                break;
            }
            if (t < 0.0) L_b = t; else R_b = t;
        }
    }

    if (moved) {
        for (int j = 0; j < d; j++) out_u[j] = cur_u[j];
        out_logl = cur_ll;
        return true;
    }
    return false;
}

NestedResult run_nested_sampling(const BayesianProblem& prob, uint64_t seed) {
    Rng rng;
    rng.seed(seed);

    const int d = prob.dim;
    const int n_live = prob.n_live;
    const int max_iters = n_live * 28;

    double* live_u = static_cast<double*>(glorp_malloc(static_cast<size_t>(n_live * d) * sizeof(double)));
    double* live_ll = static_cast<double*>(glorp_malloc(static_cast<size_t>(n_live) * sizeof(double)));
    DeadSample* dead = static_cast<DeadSample*>(glorp_malloc(static_cast<size_t>(max_iters + n_live) * sizeof(DeadSample)));

    int evals = 0;
    double max_ll = -1e30;
    for (int i = 0; i < n_live; i++) {
        double* pt = live_u + i * d;
        for (int j = 0; j < d; j++) pt[j] = rng.uniform01();
        double ll = eval_log_likelihood(prob, pt);
        evals++;
        live_ll[i] = ll;
        if (ll > max_ll) max_ll = ll;
    }

    MultiEllipsoidPool pool;
    pool.num_ellipsoids = 0;
    pool.total_volume = 1.0;

    double log_z = -1e300;
    double info_h = 0.0;
    double log_x_prev = 0.0;
    double inv_n = 1.0 / static_cast<double>(n_live);
    // Expected volume ratio per step: E[ln t] = -1/N
    double log_vol_step = log(1.0 - exp(-inv_n));

    int dead_count = 0;
    int ell_accepts = 0;
    int slice_accepts = 0;
    int rebuild_interval = (n_live >= 100) ? 12 : 8;

    for (int iter = 0; iter < max_iters; iter++) {
        // Find worst live point
        int worst = 0;
        for (int i = 1; i < n_live; i++) {
            if (live_ll[i] < live_ll[worst]) worst = i;
        }
        double log_l_star = live_ll[worst];

        // Log-weight for worst point: log(0.5 * (X_{i-1} - X_{i+1})) + log_L*
        double log_x_cur = -static_cast<double>(iter + 1) * inv_n;
        double log_dx = log_x_prev + log_vol_step;
        double log_w = log_dx + log_l_star;

        DeadSample& ds = dead[dead_count++];
        for (int j = 0; j < d; j++) ds.u[j] = live_u[worst * d + j];
        ds.log_l = log_l_star;
        ds.log_w = log_w;

        double log_z_new = logsumexp2(log_z, log_w);
        if (log_z > -1e290) {
            info_h = exp(log_w - log_z_new) * log_l_star
                   + exp(log_z - log_z_new) * (info_h + log_z)
                   - log_z_new;
        } else {
            info_h = 0.0;
        }
        log_z = log_z_new;
        log_x_prev = log_x_cur;

        // Convergence criterion: remaining evidence upper bound < tol * Z
        double log_rem = max_ll + log_x_cur;
        if (iter > n_live && (log_rem - log_z) < log(prob.tol)) {
            break;
        }

        // Periodically rebuild multi-ellipsoid bounding decomposition
        if (iter == 0 || (iter % rebuild_interval) == 0) {
            double expected_vol = exp(log_x_cur > -600.0 ? log_x_cur : -600.0);
            pool.build(d, n_live, live_u, expected_vol, 1.45);
        }

        // Replace worst point with sample strictly above log_l_star
        double cand_u[MAX_DIM];
        double cand_ll = -1e30;
        bool replaced = false;

        for (int tries = 0; tries < 20; tries++) {
            if (!pool.sample_union(rng, cand_u)) continue;
            cand_ll = eval_log_likelihood(prob, cand_u);
            evals++;
            if (cand_ll > log_l_star) {
                replaced = true;
                ell_accepts++;
                break;
            }
        }

        if (!replaced) {
            replaced = constrained_slice_mcmc_replace(
                prob, pool, n_live, live_u, live_ll, worst, log_l_star, rng,
                cand_u, cand_ll, evals
            );
            if (replaced) slice_accepts++;
        }

        if (!replaced) {
            // Fallback: copy a random surviving live point (rare near numerical saturation)
            int alt = rng.uniform_int(n_live - 1);
            if (alt >= worst) alt++;
            for (int j = 0; j < d; j++) cand_u[j] = live_u[alt * d + j];
            cand_ll = live_ll[alt];
        }

        for (int j = 0; j < d; j++) live_u[worst * d + j] = cand_u[j];
        live_ll[worst] = cand_ll;
        if (cand_ll > max_ll) max_ll = cand_ll;
    }

    // Fold remaining live points into evidence & posterior
    double log_w_rem = log_x_prev - log(static_cast<double>(n_live));
    for (int i = 0; i < n_live; i++) {
        double ll = live_ll[i];
        double log_w = log_w_rem + ll;
        DeadSample& ds = dead[dead_count++];
        for (int j = 0; j < d; j++) ds.u[j] = live_u[i * d + j];
        ds.log_l = ll;
        ds.log_w = log_w;

        double log_z_new = logsumexp2(log_z, log_w);
        if (log_z > -1e290) {
            info_h = exp(log_w - log_z_new) * ll
                   + exp(log_z - log_z_new) * (info_h + log_z)
                   - log_z_new;
        }
        log_z = log_z_new;
    }

    // Compute posterior parameter moments in physical space
    NestedResult res{};
    res.log_z = log_z;
    res.information_h = (info_h > 0.0) ? info_h : 0.0;
    res.log_z_err = sqrt(res.information_h * inv_n);
    res.max_log_l = max_ll;
    res.iterations = dead_count - n_live;
    res.total_evals = evals;
    res.ell_accepts = ell_accepts;
    res.slice_accepts = slice_accepts;

    double theta[MAX_DIM];
    for (int j = 0; j < d; j++) {
        res.post_mean[j] = 0.0;
        res.post_std[j] = 0.0;
    }
    for (int i = 0; i < dead_count; i++) {
        double w = exp(dead[i].log_w - log_z);
        map_prior(prob, dead[i].u, theta);
        for (int j = 0; j < d; j++) {
            res.post_mean[j] += w * theta[j];
        }
    }
    for (int i = 0; i < dead_count; i++) {
        double w = exp(dead[i].log_w - log_z);
        map_prior(prob, dead[i].u, theta);
        for (int j = 0; j < d; j++) {
            double diff = theta[j] - res.post_mean[j];
            res.post_std[j] += w * diff * diff;
        }
    }
    for (int j = 0; j < d; j++) {
        res.post_std[j] = sqrt(res.post_std[j] > 0.0 ? res.post_std[j] : 0.0);
    }

    glorp_free(dead);
    glorp_free(live_ll);
    glorp_free(live_u);
    return res;
}

} // namespace ns
