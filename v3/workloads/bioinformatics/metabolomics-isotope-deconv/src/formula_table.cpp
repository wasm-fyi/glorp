#include "metabolomics.hpp"
#include "yyjson.h"
#include <math.h>
#include <string.h>

/* IUPAC exact monoisotopic atomic masses */
static constexpr double MASS_C12 = 12.000000000;
static constexpr double MASS_H1  =  1.007825032;
static constexpr double MASS_N14 = 14.003074005;
static constexpr double MASS_O16 = 15.994914620;
static constexpr double MASS_P31 = 30.973761998;
static constexpr double MASS_S32 = 31.972071174;

/* Natural heavy isotope abundances */
static constexpr double P_C13 = 0.01070;
static constexpr double P_H2  = 0.000115;
static constexpr double P_N15 = 0.00364;
static constexpr double P_O18 = 0.00205;
static constexpr double P_S34 = 0.04250;

static const char *METABOLITE_CATALOG_JSON =
"["
"{\"id\":0,\"c\":3,\"h\":4,\"n\":0,\"o\":3,\"p\":0,\"s\":0,\"rt\":2.4},"
"{\"id\":1,\"c\":3,\"h\":6,\"n\":0,\"o\":3,\"p\":0,\"s\":0,\"rt\":2.8},"
"{\"id\":2,\"c\":3,\"h\":7,\"n\":1,\"o\":2,\"p\":0,\"s\":0,\"rt\":3.1},"
"{\"id\":3,\"c\":2,\"h\":5,\"n\":1,\"o\":2,\"p\":0,\"s\":0,\"rt\":3.3},"
"{\"id\":4,\"c\":3,\"h\":7,\"n\":1,\"o\":3,\"p\":0,\"s\":0,\"rt\":3.6},"
"{\"id\":5,\"c\":4,\"h\":6,\"n\":0,\"o\":4,\"p\":0,\"s\":0,\"rt\":4.2},"
"{\"id\":6,\"c\":4,\"h\":6,\"n\":0,\"o\":5,\"p\":0,\"s\":0,\"rt\":4.5},"
"{\"id\":7,\"c\":4,\"h\":7,\"n\":1,\"o\":4,\"p\":0,\"s\":0,\"rt\":4.8},"
"{\"id\":8,\"c\":5,\"h\":9,\"n\":1,\"o\":4,\"p\":0,\"s\":0,\"rt\":5.1},"
"{\"id\":9,\"c\":5,\"h\":10,\"n\":2,\"o\":3,\"p\":0,\"s\":0,\"rt\":5.2},"
"{\"id\":10,\"c\":5,\"h\":11,\"n\":1,\"o\":2,\"p\":0,\"s\":1,\"rt\":6.1},"
"{\"id\":11,\"c\":6,\"h\":13,\"n\":1,\"o\":2,\"p\":0,\"s\":0,\"rt\":6.8},"
"{\"id\":12,\"c\":6,\"h\":12,\"n\":0,\"o\":6,\"p\":0,\"s\":0,\"rt\":7.2},"
"{\"id\":13,\"c\":6,\"h\":8,\"n\":0,\"o\":7,\"p\":0,\"s\":0,\"rt\":7.9},"
"{\"id\":14,\"c\":10,\"h\":16,\"n\":5,\"o\":13,\"p\":3,\"s\":0,\"rt\":9.4},"
"{\"id\":15,\"c\":21,\"h\":27,\"n\":7,\"o\":14,\"p\":2,\"s\":0,\"rt\":10.2}"
"]";

/* Discrete polynomial convolution of a binomial distribution Bin(n, p) with step delta_m */
static void convolve_binomial(double *dist, int max_m, int n_atoms, double p_heavy, int delta_m) {
    if (n_atoms <= 0 || p_heavy <= 0.0) return;
    double q = 1.0 - p_heavy;
    double binom[MAX_ISOTOPOLOGUES] = {0};
    double c_nk = 1.0;
    double p_pow = 1.0;

    for (int k = 0; k <= n_atoms && k * delta_m < max_m; k++) {
        double q_pow = pow(q, (double)(n_atoms - k));
        binom[k * delta_m] = c_nk * p_pow * q_pow;
        c_nk = c_nk * (double)(n_atoms - k) / (double)(k + 1);
        p_pow *= p_heavy;
    }

    double out[MAX_ISOTOPOLOGUES] = {0};
    for (int i = 0; i < max_m; i++) {
        for (int j = 0; i + j < max_m; j++) {
            out[i + j] += dist[i] * binom[j];
        }
    }
    memcpy(dist, out, (size_t)max_m * sizeof(double));
}

static void compute_mid_table(const MetaboliteSpec *m, double p_c13, double p_n15, double *out) {
    memset(out, 0, MAX_ISOTOPOLOGUES * sizeof(double));
    out[0] = 1.0;
    convolve_binomial(out, MAX_ISOTOPOLOGUES, m->c, p_c13, 1);
    convolve_binomial(out, MAX_ISOTOPOLOGUES, m->h, P_H2,  1);
    convolve_binomial(out, MAX_ISOTOPOLOGUES, m->n, p_n15, 1);
    convolve_binomial(out, MAX_ISOTOPOLOGUES, m->o, P_O18, 2);
    convolve_binomial(out, MAX_ISOTOPOLOGUES, m->s, P_S34, 2);
}

MetabolomicsWorkspace *build_metabolomics_workspace(uint64_t *rng) {
    (void)rng;
    MetabolomicsWorkspace *ws = (MetabolomicsWorkspace *)glorp_calloc(1, sizeof(MetabolomicsWorkspace));

    yyjson_doc *doc = yyjson_read(METABOLITE_CATALOG_JSON, strlen(METABOLITE_CATALOG_JSON), 0);
    if (!doc) __builtin_trap();
    yyjson_val *root = yyjson_doc_get_root(doc);

    size_t idx, max;
    yyjson_val *item;
    yyjson_arr_foreach(root, idx, max, item) {
        if (ws->n_metabs >= MAX_METABOLITES) break;
        MetaboliteSpec *m = &ws->metabs[ws->n_metabs++];
        m->id = (uint16_t)yyjson_get_uint(yyjson_obj_get(item, "id"));
        m->c  = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "c"));
        m->h  = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "h"));
        m->n  = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "n"));
        m->o  = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "o"));
        m->p  = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "p"));
        m->s  = (uint8_t)yyjson_get_uint(yyjson_obj_get(item, "s"));
        m->rt_min = yyjson_get_num(yyjson_obj_get(item, "rt"));

        m->mono_mass = (double)m->c * MASS_C12
                     + (double)m->h * MASS_H1
                     + (double)m->n * MASS_N14
                     + (double)m->o * MASS_O16
                     + (double)m->p * MASS_P31
                     + (double)m->s * MASS_S32;

        /* Kendrick Mass Defect (CH2 base = 14.00000 / 14.01565) */
        double km = m->mono_mass * (14.00000 / 14.015650064);
        m->kendrick_md = floor(km + 0.5) - km;

        compute_mid_table(m, P_C13, P_N15, m->mid_nat);
        compute_mid_table(m, 0.35,  P_N15, m->mid_c13);
        compute_mid_table(m, P_C13, 0.40,  m->mid_n15);
        ws->json_records_parsed++;
    }
    yyjson_doc_free(doc);
    return ws;
}
