#include "hmm_5mc.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

// 2-state Forward-Backward HMM in log-probability space:
// State 0 = Unmethylated (U), State 1 = Methylated (M)
// Distance-dependent transition kernel between CpGs separated by d bp:
//   p_stay(d) = 0.5 + 0.44 * exp(-d / 220.0)
//   p_switch(d) = 1.0 - p_stay(d)
static inline double logsumexp2(double a, double b) {
    double m = (a > b) ? a : b;
    return m + log(exp(a - m) + exp(b - m));
}

static void smooth_read_cpg_hmm(ReadCpGObs *obs, uint32_t n) {
    if (n == 0) return;
    if (n == 1) {
        double e1 = exp(obs[0].llr);
        obs[0].post_prob = e1 / (1.0 + e1);
        return;
    }

    double *alpha0 = (double *)glorp_malloc(sizeof(double) * n);
    double *alpha1 = (double *)glorp_malloc(sizeof(double) * n);
    double *beta0  = (double *)glorp_malloc(sizeof(double) * n);
    double *beta1  = (double *)glorp_malloc(sizeof(double) * n);

    // Emission log-likelihoods relative to prior (0.5 / 0.5):
    // log P(O_i | M) - log P(O_i | U) = obs[i].llr
    // Use symmetric log-emissions: e_U = -0.5 * llr, e_M = +0.5 * llr
    const double log_half = -0.6931471805599453;
    alpha0[0] = log_half - 0.5 * obs[0].llr;
    alpha1[0] = log_half + 0.5 * obs[0].llr;

    for (uint32_t i = 1; i < n; i++) {
        int32_t dist = obs[i].ref_pos - obs[i - 1].ref_pos;
        if (dist < 1) dist = 1;
        double stay = 0.5 + 0.44 * exp(-(double)dist / 220.0);
        double sw = 1.0 - stay;
        double l_stay = log(stay);
        double l_sw = log(sw);

        double em0 = -0.5 * obs[i].llr;
        double em1 =  0.5 * obs[i].llr;

        alpha0[i] = logsumexp2(alpha0[i - 1] + l_stay, alpha1[i - 1] + l_sw) + em0;
        alpha1[i] = logsumexp2(alpha0[i - 1] + l_sw,   alpha1[i - 1] + l_stay) + em1;
    }

    beta0[n - 1] = 0.0;
    beta1[n - 1] = 0.0;
    for (uint32_t idx = n - 1; idx > 0; idx--) {
        uint32_t i = idx - 1;
        int32_t dist = obs[i + 1].ref_pos - obs[i].ref_pos;
        if (dist < 1) dist = 1;
        double stay = 0.5 + 0.44 * exp(-(double)dist / 220.0);
        double sw = 1.0 - stay;
        double l_stay = log(stay);
        double l_sw = log(sw);

        double em0 = -0.5 * obs[i + 1].llr;
        double em1 =  0.5 * obs[i + 1].llr;

        beta0[i] = logsumexp2(l_stay + em0 + beta0[i + 1], l_sw + em1 + beta1[i + 1]);
        beta1[i] = logsumexp2(l_sw + em0 + beta0[i + 1],   l_stay + em1 + beta1[i + 1]);
    }

    for (uint32_t i = 0; i < n; i++) {
        double p0 = alpha0[i] + beta0[i];
        double p1 = alpha1[i] + beta1[i];
        double norm = logsumexp2(p0, p1);
        double post_m = exp(p1 - norm);
        if (post_m < 1e-6) post_m = 1e-6;
        if (post_m > 1.0 - 1e-6) post_m = 1.0 - 1e-6;
        obs[i].post_prob = post_m;
    }

    glorp_free(alpha0);
    glorp_free(alpha1);
    glorp_free(beta0);
    glorp_free(beta1);
}

void run_cpg_hmm_and_aggregate(MethylationDataset &ds, DecodeStats &stats) {
    static constexpr uint32_t MAX_OBS_PER_READ = 512;
    ReadCpGObs *obs_buf = (ReadCpGObs *)glorp_malloc(sizeof(ReadCpGObs) * MAX_OBS_PER_READ);

    // Explicitly exercise bulk-memory zeroing on site accumulators
    memset(&stats, 0, sizeof(stats));

    for (uint32_t r = 0; r < ds.num_reads; r++) {
        const NanoporeRead &rd = ds.reads[r];
        uint32_t n_obs = decode_read_mm_ml(ds, rd, obs_buf, MAX_OBS_PER_READ, stats);
        if (n_obs == 0) continue;

        smooth_read_cpg_hmm(obs_buf, n_obs);

        for (uint32_t i = 0; i < n_obs; i++) {
            CpGSite &site = ds.sites[obs_buf[i].cpg_idx];
            double p = obs_buf[i].post_prob;
            double post_llr = log(p / (1.0 - p));

            site.post_beta_sum += p;
            site.cov_count++;

            // Standard Nanopore modkit/megalodon posterior LLR threshold call (|LLR| >= 1.1)
            if (!rd.is_reverse) {
                site.fwd_llr_sum += post_llr;
                if (post_llr >= 1.1) site.fwd_meth++;
                else if (post_llr <= -1.1) site.fwd_unmeth++;
                else site.ambiguous++;
            } else {
                site.rev_llr_sum += post_llr;
                if (post_llr >= 1.1) site.rev_meth++;
                else if (post_llr <= -1.1) site.rev_unmeth++;
                else site.ambiguous++;
            }
        }
    }

    glorp_free(obs_buf);
}
