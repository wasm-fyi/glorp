#include "hmc.h"

void compute_multichain_diagnostics(
    const ChainResult *chains,
    int n_chains,
    ChainDiagnostics *out
) {
    int dim = chains[0].dim;
    int n = chains[0].n_samples;
    out->min_ess = 1e9;
    out->max_r_hat = 0.0;

    for (int d = 0; d < dim; d++) {
        double chain_means[HMC_MAX_CHAINS];
        double chain_vars[HMC_MAX_CHAINS];
        double grand_mean = 0.0;

        for (int c = 0; c < n_chains; c++) {
            double s = 0.0;
            for (int i = 0; i < n; i++) s += chains[c].samples[i * dim + d];
            double mu = s / (double)n;
            chain_means[c] = mu;
            grand_mean += mu;

            double v = 0.0;
            for (int i = 0; i < n; i++) {
                double diff = chains[c].samples[i * dim + d] - mu;
                v += diff * diff;
            }
            chain_vars[c] = v / (double)(n - 1);
        }
        grand_mean /= (double)n_chains;

        double W = 0.0;
        double B = 0.0;
        for (int c = 0; c < n_chains; c++) {
            W += chain_vars[c];
            double dm = chain_means[c] - grand_mean;
            B += dm * dm;
        }
        W /= (double)n_chains;
        B = (n_chains > 1) ? ((double)n * B / (double)(n_chains - 1)) : 0.0;

        double var_hat = ((double)(n - 1) / (double)n) * W + (1.0 / (double)n) * B;
        double r_hat = (W > 1e-18) ? sqrt(var_hat / W) : 1.0;

        /* Multi-chain autocorrelation & Geyer initial positive sequence ESS */
        int max_lag = n / 2;
        if (max_lag > 40) max_lag = 40;
        double tau = 1.0;
        double prev_pair = 1e9;
        for (int lag = 1; lag + 1 < max_lag; lag += 2) {
            double rho1 = 0.0;
            double rho2 = 0.0;
            if (var_hat > 1e-18) {
                double cov1 = 0.0, cov2 = 0.0;
                for (int c = 0; c < n_chains; c++) {
                    const double *xs = chains[c].samples;
                    double mc = chain_means[c];
                    for (int i = 0; i < n - lag; i++) {
                        cov1 += (xs[i * dim + d] - mc) * (xs[(i + lag) * dim + d] - mc);
                    }
                    for (int i = 0; i < n - (lag + 1); i++) {
                        cov2 += (xs[i * dim + d] - mc) * (xs[(i + lag + 1) * dim + d] - mc);
                    }
                }
                cov1 /= (double)(n_chains * n);
                cov2 /= (double)(n_chains * n);
                rho1 = 1.0 - (W - cov1) / var_hat;
                rho2 = 1.0 - (W - cov2) / var_hat;
            }
            double pair = rho1 + rho2;
            if (pair <= 0.0) break;
            if (pair > prev_pair) pair = prev_pair;
            prev_pair = pair;
            tau += 2.0 * pair;
        }
        if (tau < 1.0) tau = 1.0;
        double ess = (double)(n_chains * n) / tau;

        out->mean[d] = grand_mean;
        out->var[d] = var_hat;
        out->r_hat[d] = r_hat;
        out->ess[d] = ess;
        if (ess < out->min_ess) out->min_ess = ess;
        if (r_hat > out->max_r_hat) out->max_r_hat = r_hat;
    }
}
