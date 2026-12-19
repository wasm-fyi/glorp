#ifndef METABOLOMICS_HPP
#define METABOLOMICS_HPP

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

constexpr int MAX_METABOLITES = 16;
constexpr int MAX_ISOTOPOLOGUES = 7; /* M+0 .. M+6 */
constexpr int MAX_ADDUCTS = 4;       /* [M+H]+, [M+Na]+, [M+NH4]+, [M-H2O+H]+ */
constexpr int N_WINDOWS = 10;
constexpr int N_MZ_BINS = 128;
constexpr int MAX_BASIS_COLS = 16;

struct MetaboliteSpec {
    uint16_t id;
    uint8_t c, h, n, o, p, s;
    double mono_mass;
    double kendrick_md;
    double rt_min;
    /* Binomial/polynomial convolution MID table for natural + 13C/15N enriched variants */
    double mid_nat[MAX_ISOTOPOLOGUES];
    double mid_c13[MAX_ISOTOPOLOGUES]; /* 35% 13C metabolic flux tracer */
    double mid_n15[MAX_ISOTOPOLOGUES]; /* 40% 15N metabolic flux tracer */
};

struct SpectralWindow {
    int win_id;
    double mz_start;
    double mz_step;
    int n_cols;
    uint16_t col_metab_id[MAX_BASIS_COLS];
    uint8_t  col_adduct_id[MAX_BASIS_COLS];
    uint8_t  col_label_mode[MAX_BASIS_COLS]; /* 0=nat, 1=13C, 2=15N */
    double   basis[MAX_BASIS_COLS][N_MZ_BINS]; /* A^T stored row-major by basis col */
    double   spectrum[N_MZ_BINS];              /* observed y */
    double   true_x[MAX_BASIS_COLS];
    double   solved_x[MAX_BASIS_COLS];
    double   residual_norm;
    int      neutral_loss_hits;
    bool     used_regularization;
};

struct MetabolomicsWorkspace {
    MetaboliteSpec metabs[MAX_METABOLITES];
    int n_metabs;
    SpectralWindow windows[N_WINDOWS];
    int n_windows;
    uint32_t json_records_parsed;
};

extern MetabolomicsWorkspace *g_ws;

MetabolomicsWorkspace *build_metabolomics_workspace(uint64_t *rng);
void synthesize_lcms_windows(MetabolomicsWorkspace *ws, uint64_t *rng);

extern "C" {
    void exn_reset_stats(void);
    int exn_get_fallbacks(void);
    void exn_throw_singular(int win_id, int reason);
    int nnls_solve_guarded(int win_id);
    int nnls_solve_window_raw(int win_id, double reg_lambda);
}

#endif /* METABOLOMICS_HPP */
