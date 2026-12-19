#include "hmc.h"

void dual_avg_init(DualAvgState *da, double eps0, double delta) {
    if (eps0 < 1e-4) eps0 = 1e-4;
    if (eps0 > 2.0) eps0 = 2.0;
    da->eps = eps0;
    da->eps_bar = 1.0;
    da->h_bar = 0.0;
    da->mu = log(10.0 * eps0);
    da->gamma = 0.05;
    da->t0 = 10.0;
    da->kappa = 0.75;
    da->delta = delta;
}

void dual_avg_update(DualAvgState *da, int iter, double alpha) {
    if (alpha > 1.0) alpha = 1.0;
    if (alpha < 0.0) alpha = 0.0;
    double m = (double)(iter + 1);
    double w = 1.0 / (m + da->t0);
    da->h_bar = (1.0 - w) * da->h_bar + w * (da->delta - alpha);
    double log_eps = da->mu - (sqrt(m) / da->gamma) * da->h_bar;
    if (log_eps > 2.0) log_eps = 2.0;
    if (log_eps < -10.0) log_eps = -10.0;
    da->eps = exp(log_eps);
    double eta = pow(m, -da->kappa);
    da->eps_bar = exp(eta * log_eps + (1.0 - eta) * log(da->eps_bar));
}

void welford_init(WelfordState *w, int dim) {
    w->count = 0;
    for (int i = 0; i < dim; i++) {
        w->mean[i] = 0.0;
        w->m2[i] = 0.0;
    }
}

void welford_update(WelfordState *w, const double *x) {
    w->count++;
    double inv_n = 1.0 / (double)w->count;
    for (int i = 0; i < HMC_MAX_DIM; i++) {
        double d = x[i] - w->mean[i];
        w->mean[i] += d * inv_n;
        double d2 = x[i] - w->mean[i];
        w->m2[i] += d * d2;
    }
}

void welford_finalize_inv_mass(const WelfordState *w, double *inv_mass) {
    if (w->count < 10) return;
    double n = (double)w->count;
    for (int i = 0; i < HMC_MAX_DIM; i++) {
        double var = w->m2[i] / (n - 1.0);
        /* Regularize toward 1.0 (Stan shrinkage) */
        double shrunk = (n / (n + 5.0)) * var + (5.0 / (n + 5.0)) * 1e-3;
        if (shrunk < 1e-4) shrunk = 1e-4;
        if (shrunk > 100.0) shrunk = 100.0;
        inv_mass[i] = shrunk;
    }
}

static void sample_momentum(int dim, const double *inv_mass, double *p, uint64_t *rng) {
    for (int i = 0; i < dim; i++) {
        /* p ~ N(0, M) where M = inv_mass^-1 => std = 1/sqrt(inv_mass) */
        p[i] = rand_normal(rng) / sqrt(inv_mass[i]);
    }
}

double find_reasonable_epsilon(const TargetModel *m, const double *q, const double *inv_mass, uint64_t *rng) {
    int dim = m->dim;
    double eps = 1.0;
    double q_cur[HMC_MAX_DIM], p_cur[HMC_MAX_DIM], grad[HMC_MAX_DIM];
    for (int i = 0; i < dim; i++) q_cur[i] = q[i];
    double lp0 = m->log_prob_grad(dim, q_cur, grad, m->ctx);
    sample_momentum(dim, inv_mass, p_cur, rng);
    double h0 = -lp0 + kinetic_energy(dim, p_cur, inv_mass);

    double q_next[HMC_MAX_DIM], p_next[HMC_MAX_DIM], grad_next[HMC_MAX_DIM];
    for (int i = 0; i < dim; i++) {
        q_next[i] = q_cur[i];
        p_next[i] = p_cur[i];
        grad_next[i] = grad[i];
    }
    double lp1 = lp0;
    leapfrog_step(m, inv_mass, q_next, p_next, grad_next, &lp1, eps);
    double h1 = -lp1 + kinetic_energy(dim, p_next, inv_mass);
    double d_h = h0 - h1;
    int a = (d_h > log(0.5)) ? 1 : -1;

    for (int iter = 0; iter < 16; iter++) {
        if ((a == 1 && d_h <= log(0.5)) || (a == -1 && d_h >= log(0.5))) break;
        eps = (a == 1) ? (2.0 * eps) : (0.5 * eps);
        if (eps < 1e-6 || eps > 4.0) break;
        for (int i = 0; i < dim; i++) {
            q_next[i] = q_cur[i];
            p_next[i] = p_cur[i];
            grad_next[i] = grad[i];
        }
        lp1 = lp0;
        leapfrog_step(m, inv_mass, q_next, p_next, grad_next, &lp1, eps);
        h1 = -lp1 + kinetic_energy(dim, p_next, inv_mass);
        d_h = h0 - h1;
    }
    return eps;
}

void run_hmc_chain(
    const TargetModel *m,
    const double *q_init,
    int n_warmup,
    int n_samples,
    int n_leapfrog,
    double target_accept,
    uint64_t seed,
    ChainResult *out
) {
    int dim = m->dim;
    uint64_t rng = seed;
    double q[HMC_MAX_DIM], grad[HMC_MAX_DIM], inv_mass[HMC_MAX_DIM];
    for (int i = 0; i < dim; i++) {
        q[i] = q_init[i];
        inv_mass[i] = 1.0;
    }
    double lp = m->log_prob_grad(dim, q, grad, m->ctx);

    double eps0 = find_reasonable_epsilon(m, q, inv_mass, &rng);
    DualAvgState da;
    dual_avg_init(&da, eps0, target_accept);

    WelfordState welford;
    welford_init(&welford, dim);

    out->dim = dim;
    out->n_samples = n_samples;
    out->samples = (double *)glorp_malloc((size_t)(n_samples * dim) * sizeof(double));
    out->n_divergent = 0;
    out->total_leapfrogs = 0.0;

    int accepted_post = 0;
    int total_iters = n_warmup + n_samples;

    for (int it = 0; it < total_iters; it++) {
        double p[HMC_MAX_DIM], q_prop[HMC_MAX_DIM], p_prop[HMC_MAX_DIM], g_prop[HMC_MAX_DIM];
        sample_momentum(dim, inv_mass, p, &rng);
        double h0 = -lp + kinetic_energy(dim, p, inv_mass);

        for (int i = 0; i < dim; i++) {
            q_prop[i] = q[i];
            p_prop[i] = p[i];
            g_prop[i] = grad[i];
        }
        double lp_prop = lp;
        double step_eps = (it < n_warmup) ? da.eps : da.eps_bar;

        for (int l = 0; l < n_leapfrog; l++) {
            leapfrog_step(m, inv_mass, q_prop, p_prop, g_prop, &lp_prop, step_eps);
        }
        out->total_leapfrogs += (double)n_leapfrog;

        double h1 = -lp_prop + kinetic_energy(dim, p_prop, inv_mass);
        double d_h = h1 - h0;
        double alpha = (d_h <= 0.0) ? 1.0 : (d_h < 50.0 ? exp(-d_h) : 0.0);
        if (!isfinite(h1) || d_h > 1000.0) {
            alpha = 0.0;
            if (it >= n_warmup) out->n_divergent++;
        }

        if (rand_uniform01(&rng) < alpha) {
            for (int i = 0; i < dim; i++) {
                q[i] = q_prop[i];
                grad[i] = g_prop[i];
            }
            lp = lp_prop;
            if (it >= n_warmup) accepted_post++;
        }

        if (it < n_warmup) {
            dual_avg_update(&da, it, alpha);
            if (it >= n_warmup / 4 && it < (3 * n_warmup) / 4) {
                welford_update(&welford, q);
            }
            if (it == (3 * n_warmup) / 4) {
                welford_finalize_inv_mass(&welford, inv_mass);
                double re_eps = find_reasonable_epsilon(m, q, inv_mass, &rng);
                dual_avg_init(&da, re_eps, target_accept);
            }
        } else {
            int s_idx = it - n_warmup;
            for (int i = 0; i < dim; i++) {
                out->samples[s_idx * dim + i] = q[i];
            }
        }
    }

    out->adapted_eps = da.eps_bar;
    out->accept_rate = (double)accepted_post / (double)n_samples;
    for (int i = 0; i < dim; i++) out->inv_mass[i] = inv_mass[i];
}

typedef struct {
    double q_minus[HMC_MAX_DIM];
    double p_minus[HMC_MAX_DIM];
    double g_minus[HMC_MAX_DIM];
    double q_plus[HMC_MAX_DIM];
    double p_plus[HMC_MAX_DIM];
    double g_plus[HMC_MAX_DIM];
    double q_prime[HMC_MAX_DIM];
    double g_prime[HMC_MAX_DIM];
    double lp_prime;
    int n_valid;
    int s_flag;
    double alpha_sum;
    int n_alpha;
    int leapfrogs;
    int divergent;
} NutsTree;

static inline bool check_uturn(int dim, const double *q_minus, const double *q_plus, const double *p_minus, const double *p_plus) {
    double dot_minus = 0.0;
    double dot_plus = 0.0;
    for (int i = 0; i < dim; i++) {
        double dq = q_plus[i] - q_minus[i];
        dot_minus += dq * p_minus[i];
        dot_plus += dq * p_plus[i];
    }
    return (dot_minus < 0.0) || (dot_plus < 0.0);
}

static void build_tree(
    const TargetModel *m,
    const double *inv_mass,
    const double *q,
    const double *p,
    const double *grad,
    double lp,
    double log_u,
    int dir,
    int depth,
    double eps,
    double h0,
    uint64_t *rng,
    NutsTree *out
) {
    int dim = m->dim;
    if (depth == 0) {
        double q1[HMC_MAX_DIM], p1[HMC_MAX_DIM], g1[HMC_MAX_DIM];
        for (int i = 0; i < dim; i++) {
            q1[i] = q[i];
            p1[i] = p[i];
            g1[i] = grad[i];
        }
        double lp1 = lp;
        leapfrog_step(m, inv_mass, q1, p1, g1, &lp1, (double)dir * eps);

        double h1 = -lp1 + kinetic_energy(dim, p1, inv_mass);
        double d_h = h1 - h0;

        for (int i = 0; i < dim; i++) {
            out->q_minus[i] = q1[i];
            out->p_minus[i] = p1[i];
            out->g_minus[i] = g1[i];
            out->q_plus[i] = q1[i];
            out->p_plus[i] = p1[i];
            out->g_plus[i] = g1[i];
            out->q_prime[i] = q1[i];
            out->g_prime[i] = g1[i];
        }
        out->lp_prime = lp1;
        out->leapfrogs = 1;
        out->divergent = (!isfinite(h1) || d_h > 1000.0) ? 1 : 0;
        out->n_valid = (!out->divergent && log_u <= -h1) ? 1 : 0;
        out->s_flag = (!out->divergent && d_h < 1000.0) ? 1 : 0;
        double a = (d_h <= 0.0) ? 1.0 : (d_h < 50.0 ? exp(-d_h) : 0.0);
        if (out->divergent) a = 0.0;
        out->alpha_sum = a;
        out->n_alpha = 1;
        return;
    }

    NutsTree left;
    build_tree(m, inv_mass, q, p, grad, lp, log_u, dir, depth - 1, eps, h0, rng, &left);

    if (left.s_flag == 1) {
        NutsTree right;
        if (dir == -1) {
            double lp_l = m->log_prob_grad(dim, left.q_minus, left.g_minus, m->ctx);
            build_tree(m, inv_mass, left.q_minus, left.p_minus, left.g_minus, lp_l, log_u, dir, depth - 1, eps, h0, rng, &right);
            for (int i = 0; i < dim; i++) {
                left.q_minus[i] = right.q_minus[i];
                left.p_minus[i] = right.p_minus[i];
                left.g_minus[i] = right.g_minus[i];
            }
        } else {
            double lp_r = m->log_prob_grad(dim, left.q_plus, left.g_plus, m->ctx);
            build_tree(m, inv_mass, left.q_plus, left.p_plus, left.g_plus, lp_r, log_u, dir, depth - 1, eps, h0, rng, &right);
            for (int i = 0; i < dim; i++) {
                left.q_plus[i] = right.q_plus[i];
                left.p_plus[i] = right.p_plus[i];
                left.g_plus[i] = right.g_plus[i];
            }
        }

        int total_n = left.n_valid + right.n_valid;
        if (total_n > 0) {
            double prob = (double)right.n_valid / (double)total_n;
            if (rand_uniform01(rng) < prob) {
                for (int i = 0; i < dim; i++) {
                    left.q_prime[i] = right.q_prime[i];
                    left.g_prime[i] = right.g_prime[i];
                }
                left.lp_prime = right.lp_prime;
            }
        }
        left.n_valid = total_n;
        left.alpha_sum += right.alpha_sum;
        left.n_alpha += right.n_alpha;
        left.leapfrogs += right.leapfrogs;
        left.divergent += right.divergent;
        left.s_flag = (right.s_flag == 1 && !check_uturn(dim, left.q_minus, left.q_plus, left.p_minus, left.p_plus)) ? 1 : 0;
    }

    *out = left;
}

void run_nuts_chain(
    const TargetModel *m,
    const double *q_init,
    int n_warmup,
    int n_samples,
    int max_tree_depth,
    double target_accept,
    uint64_t seed,
    ChainResult *out
) {
    int dim = m->dim;
    uint64_t rng = seed;
    double q[HMC_MAX_DIM], grad[HMC_MAX_DIM], inv_mass[HMC_MAX_DIM];
    for (int i = 0; i < dim; i++) {
        q[i] = q_init[i];
        inv_mass[i] = 1.0;
    }
    double lp = m->log_prob_grad(dim, q, grad, m->ctx);

    double eps0 = find_reasonable_epsilon(m, q, inv_mass, &rng);
    DualAvgState da;
    dual_avg_init(&da, eps0, target_accept);

    WelfordState welford;
    welford_init(&welford, dim);

    out->dim = dim;
    out->n_samples = n_samples;
    out->samples = (double *)glorp_malloc((size_t)(n_samples * dim) * sizeof(double));
    out->n_divergent = 0;
    out->total_leapfrogs = 0.0;

    double post_alpha_sum = 0.0;
    int total_iters = n_warmup + n_samples;

    for (int it = 0; it < total_iters; it++) {
        double p0[HMC_MAX_DIM];
        sample_momentum(dim, inv_mass, p0, &rng);
        double h0 = -lp + kinetic_energy(dim, p0, inv_mass);
        double u_slice = rand_uniform01(&rng);
        if (u_slice < 1e-15) u_slice = 1e-15;
        double log_u = -h0 + log(u_slice);

        double q_minus[HMC_MAX_DIM], p_minus[HMC_MAX_DIM], g_minus[HMC_MAX_DIM];
        double q_plus[HMC_MAX_DIM], p_plus[HMC_MAX_DIM], g_plus[HMC_MAX_DIM];
        for (int i = 0; i < dim; i++) {
            q_minus[i] = q[i]; p_minus[i] = p0[i]; g_minus[i] = grad[i];
            q_plus[i]  = q[i]; p_plus[i]  = p0[i]; g_plus[i]  = grad[i];
        }
        double lp_minus = lp, lp_plus = lp;
        int n_valid = 1;
        int s_flag = 1;
        double alpha_sum = 0.0;
        int n_alpha = 0;
        double step_eps = (it < n_warmup) ? da.eps : da.eps_bar;

        for (int j = 0; j < max_tree_depth && s_flag == 1; j++) {
            int dir = (rand_uniform01(&rng) < 0.5) ? -1 : 1;
            NutsTree sub;
            if (dir == -1) {
                build_tree(m, inv_mass, q_minus, p_minus, g_minus, lp_minus, log_u, dir, j, step_eps, h0, &rng, &sub);
                for (int i = 0; i < dim; i++) {
                    q_minus[i] = sub.q_minus[i];
                    p_minus[i] = sub.p_minus[i];
                    g_minus[i] = sub.g_minus[i];
                }
                lp_minus = m->log_prob_grad(dim, q_minus, g_minus, m->ctx);
            } else {
                build_tree(m, inv_mass, q_plus, p_plus, g_plus, lp_plus, log_u, dir, j, step_eps, h0, &rng, &sub);
                for (int i = 0; i < dim; i++) {
                    q_plus[i] = sub.q_plus[i];
                    p_plus[i] = sub.p_plus[i];
                    g_plus[i] = sub.g_plus[i];
                }
                lp_plus = m->log_prob_grad(dim, q_plus, g_plus, m->ctx);
            }

            out->total_leapfrogs += (double)sub.leapfrogs;
            if (it >= n_warmup) out->n_divergent += sub.divergent;

            if (sub.s_flag == 1 && sub.n_valid > 0) {
                double accept_prob = (double)sub.n_valid / (double)n_valid;
                if (accept_prob > 1.0) accept_prob = 1.0;
                if (rand_uniform01(&rng) < accept_prob) {
                    for (int i = 0; i < dim; i++) {
                        q[i] = sub.q_prime[i];
                        grad[i] = sub.g_prime[i];
                    }
                    lp = sub.lp_prime;
                }
            }
            n_valid += sub.n_valid;
            alpha_sum += sub.alpha_sum;
            n_alpha += sub.n_alpha;
            s_flag = (sub.s_flag == 1 && !check_uturn(dim, q_minus, q_plus, p_minus, p_plus)) ? 1 : 0;
        }

        double mean_alpha = n_alpha > 0 ? (alpha_sum / (double)n_alpha) : 0.0;
        if (it < n_warmup) {
            dual_avg_update(&da, it, mean_alpha);
            if (it >= n_warmup / 4 && it < (3 * n_warmup) / 4) {
                welford_update(&welford, q);
            }
            if (it == (3 * n_warmup) / 4) {
                welford_finalize_inv_mass(&welford, inv_mass);
                double re_eps = find_reasonable_epsilon(m, q, inv_mass, &rng);
                dual_avg_init(&da, re_eps, target_accept);
            }
        } else {
            post_alpha_sum += mean_alpha;
            int s_idx = it - n_warmup;
            for (int i = 0; i < dim; i++) {
                out->samples[s_idx * dim + i] = q[i];
            }
        }
    }

    out->adapted_eps = da.eps_bar;
    out->accept_rate = post_alpha_sum / (double)n_samples;
    for (int i = 0; i < dim; i++) out->inv_mass[i] = inv_mass[i];
}
