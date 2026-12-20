#include "hmc.h"

/* 1. Correlated AR(1) Multivariate Normal:
 * Precision matrix Q_{ii} = (1 + rho^2)/(1 - rho^2) for interior, 1/(1-rho^2) at ends,
 * Q_{i,i+1} = Q_{i+1,i} = -rho / (1 - rho^2) */
static double ar1_mvn_log_prob_grad(int dim, const double *q, double *grad, const void *vctx) {
    const Ar1MvnCtx *ctx = (const Ar1MvnCtx *)vctx;
    double rho = ctx->rho;
    double inv_1mr2 = 1.0 / (1.0 - rho * rho);

    double d[HMC_MAX_DIM];
    for (int i = 0; i < dim; i++) d[i] = q[i] - ctx->mu[i];

    double quad = d[0] * d[0];
    for (int i = 1; i < dim; i++) {
        double diff = d[i] - rho * d[i - 1];
        quad += diff * diff * inv_1mr2;
    }

    /* Gradient of -0.5 * [d0^2 + sum_{i=1}^{n-1} (d_i - rho d_{i-1})^2 / (1-rho^2)] */
    for (int i = 0; i < dim; i++) grad[i] = 0.0;
    grad[0] -= d[0];
    for (int i = 1; i < dim; i++) {
        double diff = (d[i] - rho * d[i - 1]) * inv_1mr2;
        grad[i] -= diff;
        grad[i - 1] += rho * diff;
    }

    return -0.5 * quad;
}

void init_ar1_mvn_model(TargetModel *m, Ar1MvnCtx *ctx, int dim, double rho) {
    ctx->rho = rho;
    for (int i = 0; i < dim; i++) {
        ctx->mu[i] = 0.4 * sin(0.6 * (double)(i + 1));
    }
    m->dim = dim;
    m->log_prob_grad = ar1_mvn_log_prob_grad;
    m->ctx = ctx;
}

/* 2. Neal's Funnel (non-centered / softly-tempered hierarchical geometry):
 * v ~ N(0, sigma_v^2), x_i | v ~ N(0, exp(v)) for i = 1..dim-1 */
static double funnel_log_prob_grad(int dim, const double *q, double *grad, const void *vctx) {
    const FunnelCtx *ctx = (const FunnelCtx *)vctx;
    double v = q[0];
    if (v > 12.0) v = 12.0;
    if (v < -12.0) v = -12.0;
    double inv_sv2 = 1.0 / (ctx->sigma_v * ctx->sigma_v);
    double exp_neg_v = exp(-v);

    double lp = -0.5 * v * v * inv_sv2;
    double gv = -v * inv_sv2;

    for (int i = 1; i < dim; i++) {
        double x = q[i];
        double x2 = x * x;
        lp += -0.5 * (v + x2 * exp_neg_v);
        gv += -0.5 + 0.5 * x2 * exp_neg_v;
        grad[i] = -x * exp_neg_v;
    }
    grad[0] = gv;
    return lp;
}

void init_funnel_model(TargetModel *m, FunnelCtx *ctx, int dim, double sigma_v) {
    ctx->sigma_v = sigma_v;
    m->dim = dim;
    m->log_prob_grad = funnel_log_prob_grad;
    m->ctx = ctx;
}

/* 3. Bayesian Logistic Regression posterior with Gaussian prior */
static double logreg_log_prob_grad(int dim, const double *q, double *grad, const void *vctx) {
    const LogRegCtx *ctx = (const LogRegCtx *)vctx;
    double lp = 0.0;
    for (int j = 0; j < dim; j++) {
        lp -= 0.5 * ctx->prior_inv_var * q[j] * q[j];
        grad[j] = -ctx->prior_inv_var * q[j];
    }

    for (int n = 0; n < HMC_LOGREG_N; n++) {
        const double *row = ctx->X + n * HMC_LOGREG_D;
        double eta = 0.0;
        for (int j = 0; j < dim; j++) eta += row[j] * q[j];

        /* Numerically stable log-sigmoid and (y - p) */
        double p;
        double log1p_exp;
        if (eta >= 0.0) {
            double en = exp(-eta);
            p = 1.0 / (1.0 + en);
            log1p_exp = eta + log(1.0 + en);
        } else {
            double ep = exp(eta);
            p = ep / (1.0 + ep);
            log1p_exp = log(1.0 + ep);
        }
        double y = (double)ctx->y[n];
        lp += y * eta - log1p_exp;
        double err = y - p;
        for (int j = 0; j < dim; j++) {
            grad[j] += err * row[j];
        }
    }
    return lp;
}

void init_logreg_model(TargetModel *m, LogRegCtx *ctx, uint64_t seed) {
    uint64_t rng = seed;
    double w_true[HMC_LOGREG_D] = { 1.1, -0.85, 0.65, -0.5, 0.4, -0.3, 0.25, -0.2 };
    ctx->prior_inv_var = 0.25;

    for (int n = 0; n < HMC_LOGREG_N; n++) {
        double eta = 0.0;
        for (int j = 0; j < HMC_LOGREG_D; j++) {
            double x = rand_normal(&rng) * 0.8 + (j == 0 ? 0.35 : 0.0);
            ctx->X[n * HMC_LOGREG_D + j] = x;
            eta += w_true[j] * x;
        }
        double prob = 1.0 / (1.0 + exp(-eta));
        ctx->y[n] = (rand_uniform01(&rng) < prob) ? 1 : 0;
    }

    m->dim = HMC_LOGREG_D;
    m->log_prob_grad = logreg_log_prob_grad;
    m->ctx = ctx;
}

bool verify_model_gradients(const TargetModel *m, const double *q_test) {
    double g_ana[HMC_MAX_DIM];
    double qp[HMC_MAX_DIM], qm[HMC_MAX_DIM], g_tmp[HMC_MAX_DIM];
    m->log_prob_grad(m->dim, q_test, g_ana, m->ctx);

    const double h = 1e-6;
    for (int i = 0; i < m->dim; i++) {
        qp[i] = q_test[i];
        qm[i] = q_test[i];
    }
    for (int i = 0; i < m->dim; i++) {
        qp[i] = q_test[i] + h;
        qm[i] = q_test[i] - h;
        double lp_p = m->log_prob_grad(m->dim, qp, g_tmp, m->ctx);
        double lp_m = m->log_prob_grad(m->dim, qm, g_tmp, m->ctx);
        qp[i] = q_test[i];
        qm[i] = q_test[i];
        double g_fd = (lp_p - lp_m) / (2.0 * h);
        if (fabs(g_fd - g_ana[i]) > 1e-5 * (1.0 + fabs(g_ana[i]))) {
            return false;
        }
    }
    return true;
}
