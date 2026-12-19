#include "pairhmm.h"
#include <math.h>

static double phred_to_prob(int q) {
    if (q < 2) q = 2;
    if (q >= PAIRHMM_MAX_PHRED) q = PAIRHMM_MAX_PHRED - 1;
    return pow(10.0, -0.1 * (double)q);
}

void pairhmm_init_tables(PairHmmTables *tbl) {
    for (int q = 0; q < PAIRHMM_MAX_PHRED; q++) {
        double p_err = phred_to_prob(q);
        /* Divide error across 3 alternate bases per GATK PairHMM convention */
        tbl->qual_to_error[q] = (float)(p_err / 3.0);
        tbl->qual_to_match[q] = (float)(1.0 - p_err);
        tbl->match_to_ins[q] = (float)p_err;
        tbl->match_to_del[q] = (float)p_err;
        tbl->indel_to_indel[q] = (float)p_err;
        tbl->indel_to_match[q] = (float)(1.0 - p_err);
    }

    for (int qi = 0; qi < PAIRHMM_MAX_PHRED; qi++) {
        double pi = phred_to_prob(qi);
        for (int qd = 0; qd < PAIRHMM_MAX_PHRED; qd++) {
            double pd = phred_to_prob(qd);
            double m2m = 1.0 - pi - pd;
            if (m2m < 1e-6) m2m = 1e-6;
            tbl->match_to_match[qi][qd] = (float)m2m;
        }
    }
}

double pairhmm_logsumexp(const double *vals, size_t n) {
    if (n == 0) return -1e300;
    double mx = vals[0];
    for (size_t i = 1; i < n; i++) {
        if (vals[i] > mx) mx = vals[i];
    }
    if (mx < -1e200) return mx;
    double sum = 0.0;
    for (size_t i = 0; i < n; i++) {
        double d = vals[i] - mx;
        if (d > -60.0) sum += exp(d);
    }
    return mx + log(sum);
}
