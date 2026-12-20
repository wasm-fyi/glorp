#include "vegas.h"
#include <stdlib.h>

static inline double rng_uniform01(uint64_t *state) {
    uint64_t z = glorp_splitmix64(state) >> 11;
    return (double)z * (1.0 / 9007199254740992.0);
}

VegasGrid *vegas_create(int dim, int nbins, int strata_per_axis, int samples_per_stratum, double alpha, uint64_t seed) {
    VegasGrid *vg = (VegasGrid *)glorp_malloc(sizeof(VegasGrid));
    vg->dim = dim;
    vg->nbins = nbins;
    vg->n_strata_per_axis = strata_per_axis;
    vg->samples_per_stratum = samples_per_stratum;
    vg->alpha = alpha;
    vg->rng_state = seed;

    vg->xi = (double *)glorp_calloc((size_t)(dim * (nbins + 1)), sizeof(double));
    vg->d_acc = (double *)glorp_calloc((size_t)(dim * nbins), sizeof(double));
    vg->d_cnt = (int *)glorp_calloc((size_t)(dim * nbins), sizeof(int));
    vg->m_wt = (double *)glorp_calloc((size_t)nbins, sizeof(double));
    vg->xi_new = (double *)glorp_calloc((size_t)(nbins + 1), sizeof(double));

    for (int d = 0; d < dim; d++) {
        double *row = vg->xi + d * (nbins + 1);
        for (int i = 0; i <= nbins; i++) {
            row[i] = (double)i / (double)nbins;
        }
    }
    return vg;
}

static void vegas_refine_grid(VegasGrid *vg) {
    int dim = vg->dim;
    int nb = vg->nbins;
    double alpha = vg->alpha;

    for (int d = 0; d < dim; d++) {
        double *row = vg->xi + d * (nb + 1);
        const double *acc = vg->d_acc + d * nb;
        const int *cnt = vg->d_cnt + d * nb;

        /* Normalize bin weights by sample count and smooth with (1, 6, 1)/8 kernel */
        double avg[VEGAS_NBINS];
        for (int i = 0; i < nb; i++) {
            avg[i] = cnt[i] > 0 ? acc[i] / (double)cnt[i] : 0.0;
        }

        double smoothed[VEGAS_NBINS];
        double total = 0.0;
        for (int i = 0; i < nb; i++) {
            double s;
            if (i == 0) {
                s = (7.0 * avg[0] + avg[1]) / 8.0;
            } else if (i == nb - 1) {
                s = (avg[nb - 2] + 7.0 * avg[nb - 1]) / 8.0;
            } else {
                s = (avg[i - 1] + 6.0 * avg[i] + avg[i + 1]) / 8.0;
            }
            smoothed[i] = s;
            total += s;
        }

        if (total <= 1e-30) continue;

        /* Lepage damping transform: ((r - 1) / ln(r))^alpha */
        double m_sum = 0.0;
        for (int i = 0; i < nb; i++) {
            double r = smoothed[i] / total;
            double m = 0.0;
            if (r > 1e-16) {
                double inv_r = r < 1e-12 ? 1e-12 : r;
                double ln_r = log(inv_r);
                double ratio = (inv_r - 1.0) / ln_r;
                if (ratio < 0.0) ratio = 0.0;
                m = pow(ratio, alpha);
            }
            vg->m_wt[i] = m;
            m_sum += m;
        }

        if (m_sum <= 1e-30) continue;

        double target_mass = m_sum / (double)nb;
        vg->xi_new[0] = 0.0;
        int k = 0;
        double accum = 0.0;
        double prev_x = 0.0;
        double cur_x = row[1];
        double cur_m = vg->m_wt[0];

        for (int i = 1; i < nb; i++) {
            double need = target_mass;
            while (accum + cur_m < need && k + 1 < nb) {
                accum += cur_m;
                k++;
                prev_x = row[k];
                cur_x = row[k + 1];
                cur_m = vg->m_wt[k];
            }
            double rem = need - accum;
            double frac = cur_m > 1e-30 ? rem / cur_m : 0.0;
            if (frac < 0.0) frac = 0.0;
            if (frac > 1.0) frac = 1.0;
            vg->xi_new[i] = prev_x + frac * (cur_x - prev_x);
            /* Consume rem from current bin */
            cur_m -= rem;
            prev_x = vg->xi_new[i];
            accum = 0.0;
        }
        vg->xi_new[nb] = 1.0;

        for (int i = 0; i <= nb; i++) {
            row[i] = vg->xi_new[i];
        }
    }
}

static void vegas_eval_stage(VegasGrid *vg, vegas_fn fn, void *userdata, double *out_mean, double *out_var) {
    int dim = vg->dim;
    int nb = vg->nbins;
    int ns = vg->n_strata_per_axis;
    int sps = vg->samples_per_stratum;

    for (int i = 0; i < dim * nb; i++) {
        vg->d_acc[i] = 0.0;
        vg->d_cnt[i] = 0;
    }

    int total_strata = 1;
    for (int d = 0; d < dim; d++) total_strata *= ns;

    double total_samples = (double)total_strata * (double)sps;
    double x[VEGAS_MAX_DIM];
    int bin_idx[VEGAS_MAX_DIM];
    int strata_coord[VEGAS_MAX_DIM];

    double sum_f = 0.0;
    double sum_f2 = 0.0;
    double var_sum = 0.0;

    for (int s = 0; s < total_strata; s++) {
        int tmp = s;
        for (int d = 0; d < dim; d++) {
            strata_coord[d] = tmp % ns;
            tmp /= ns;
        }

        double fb = 0.0;
        double fb2 = 0.0;
        for (int p = 0; p < sps; p++) {
            double w = 1.0;
            for (int d = 0; d < dim; d++) {
                double u = ((double)strata_coord[d] + rng_uniform01(&vg->rng_state)) / (double)ns;
                double y = u * (double)nb;
                int b = (int)y;
                if (b < 0) b = 0;
                if (b >= nb) b = nb - 1;
                double frac = y - (double)b;

                const double *row = vg->xi + d * (nb + 1);
                double dx = row[b + 1] - row[b];
                x[d] = row[b] + frac * dx;
                bin_idx[d] = b;
                w *= (double)nb * dx;
            }

            double val = fn(dim, x, userdata) * w;
            fb += val;
            fb2 += val * val;

            double val2 = val * val;
            for (int d = 0; d < dim; d++) {
                int off = d * nb + bin_idx[d];
                vg->d_acc[off] += val2;
                vg->d_cnt[off] += 1;
            }
        }

        sum_f += fb;
        sum_f2 += fb2;

        double s_mean = fb / (double)sps;
        double s_var = fb2 / (double)sps - s_mean * s_mean;
        if (sps > 1 && s_var > 0.0) {
            var_sum += s_var / (double)(sps - 1);
        }
    }

    double mean = sum_f / total_samples;
    double var;
    if (sps > 1 && var_sum > 0.0) {
        var = var_sum / ((double)total_strata * (double)total_strata);
    } else {
        var = (sum_f2 / total_samples - mean * mean) / total_samples;
    }
    if (var < 1e-24) var = 1e-24;

    *out_mean = mean;
    *out_var = var;
}

void vegas_run(VegasGrid *vg, vegas_fn fn, void *userdata, int warmup_stages, int eval_stages, VegasResult *out) {
    double stage_mean = 0.0;
    double stage_var = 0.0;
    double init_std = 0.0;

    for (int st = 0; st < warmup_stages; st++) {
        vegas_eval_stage(vg, fn, userdata, &stage_mean, &stage_var);
        if (st == 0) init_std = sqrt(stage_var);
        vegas_refine_grid(vg);
    }

    double w_sum = 0.0;
    double wi_sum = 0.0;
    double wi2_sum = 0.0;
    double last_std = 0.0;

    for (int st = 0; st < eval_stages; st++) {
        vegas_eval_stage(vg, fn, userdata, &stage_mean, &stage_var);
        last_std = sqrt(stage_var);
        double w = 1.0 / stage_var;
        w_sum += w;
        wi_sum += w * stage_mean;
        wi2_sum += w * stage_mean * stage_mean;
        vegas_refine_grid(vg);
    }

    double comb_mean = wi_sum / w_sum;
    double comb_var = 1.0 / w_sum;
    double chi2 = wi2_sum - comb_mean * wi_sum;
    if (chi2 < 0.0) chi2 = 0.0;

    out->estimate = comb_mean;
    out->std_err = sqrt(comb_var);
    out->chi2_per_dof = eval_stages > 1 ? chi2 / (double)(eval_stages - 1) : 0.0;
    out->initial_std_err = init_std;
    out->final_stage_std_err = last_std;
}
