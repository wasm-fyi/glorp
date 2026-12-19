#include "metabolomics.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static constexpr double MASS_PROTON = 1.007276467;
static constexpr double MASS_NA_ION = 22.9892180;
static constexpr double MASS_NH4_ION = 18.0338230;
static constexpr double MASS_H2O_LOSS = -17.003288; /* -H2O + H+ */
static constexpr double DELTA_C13 = 1.003354838;
static constexpr double DELTA_N15 = 0.997034893;

static double adduct_mass_offset(uint8_t adduct_id) {
    switch (adduct_id) {
        case 0: return MASS_PROTON;
        case 1: return MASS_NA_ION;
        case 2: return MASS_NH4_ION;
        default: return MASS_H2O_LOSS;
    }
}

static inline double dot_f64_relaxed(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 2 <= n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_relaxed_madd(va, vb, acc);
    }
    double t[2];
    wasm_v128_store(t, acc);
    double sum = t[0] + t[1];
    for (; i < n; i++) sum += a[i] * b[i];
    return sum;
}

static void add_envelope_to_col(
    const MetaboliteSpec *m,
    uint8_t adduct_id,
    uint8_t label_mode,
    double mz_start,
    double mz_step,
    double sigma_mz,
    double *col_out
) {
    memset(col_out, 0, N_MZ_BINS * sizeof(double));
    double base_mz = m->mono_mass + adduct_mass_offset(adduct_id);
    const double *mid = (label_mode == 0) ? m->mid_nat : ((label_mode == 1) ? m->mid_c13 : m->mid_n15);
    double d_iso = (label_mode == 2) ? DELTA_N15 : DELTA_C13;
    double inv_2s2 = 1.0 / (2.0 * sigma_mz * sigma_mz);

    for (int k = 0; k < MAX_ISOTOPOLOGUES; k++) {
        if (mid[k] < 1e-6) continue;
        double peak_mz = base_mz + (double)k * d_iso;
        for (int b = 0; b < N_MZ_BINS; b++) {
            double mz = mz_start + (double)b * mz_step;
            double diff = mz - peak_mz;
            double arg = diff * diff * inv_2s2;
            if (arg < 18.0) {
                col_out[b] += mid[k] * exp(-arg);
            }
        }
    }
}

void synthesize_lcms_windows(MetabolomicsWorkspace *ws, uint64_t *rng) {
    ws->n_windows = N_WINDOWS;

    for (int w = 0; w < N_WINDOWS; w++) {
        SpectralWindow *win = &ws->windows[w];
        win->win_id = w;
        int base_m = (w * 2) % ws->n_metabs;
        const MetaboliteSpec *m0 = &ws->metabs[base_m];
        win->mz_start = floor(m0->mono_mass + MASS_PROTON) - 1.5;
        win->mz_step = 0.08; /* 80 mDa profile bin step (~10 Da span across 128 bins) */
        double sigma = (w == 3 || w == 7) ? 0.025 : 0.038;

        int ncols = 0;
        /* Add primary metabolite across 3 labeling states (natural, 13C tracer, 15N tracer) */
        for (uint8_t lm = 0; lm < 3; lm++) {
            win->col_metab_id[ncols] = m0->id;
            win->col_adduct_id[ncols] = 0;
            win->col_label_mode[ncols] = lm;
            add_envelope_to_col(m0, 0, lm, win->mz_start, win->mz_step, sigma, win->basis[ncols]);
            win->true_x[ncols] = 200.0 + (double)(glorp_splitmix64(rng) % 600ULL);
            ncols++;
        }

        /* Add co-eluting second metabolite / neutral-loss adduct within the window */
        const MetaboliteSpec *m1 = &ws->metabs[(base_m + 1) % ws->n_metabs];
        for (uint8_t lm = 0; lm < 2; lm++) {
            win->col_metab_id[ncols] = m1->id;
            win->col_adduct_id[ncols] = 0;
            win->col_label_mode[ncols] = lm;
            add_envelope_to_col(m1, 0, lm, win->mz_start, win->mz_step, sigma, win->basis[ncols]);
            win->true_x[ncols] = (lm == 0) ? (150.0 + (double)(glorp_splitmix64(rng) % 400ULL)) : 0.0;
            ncols++;
        }

        /* Deliberately inject a near-collinear isobaric column in windows 3 & 7 to exercise Wasm exception fallback */
        if (w == 3 || w == 7) {
            win->col_metab_id[ncols] = m0->id;
            win->col_adduct_id[ncols] = 0;
            win->col_label_mode[ncols] = 0;
            add_envelope_to_col(m0, 0, 0, win->mz_start, win->mz_step, sigma, win->basis[ncols]);
            win->true_x[ncols] = 0.0;
            ncols++;
        }

        win->n_cols = ncols;

        /* Synthesize observed spectrum y = sum_c true_x[c] * basis[c] + noise + neutral-loss peaks */
        memset(win->spectrum, 0, sizeof(win->spectrum));
        for (int c = 0; c < ncols; c++) {
            double amp = win->true_x[c];
            if (amp <= 0.0) continue;
            for (int b = 0; b < N_MZ_BINS; b++) {
                win->spectrum[b] += amp * win->basis[c][b];
            }
        }
        /* Inject a small -H2O neutral-loss adduct peak in even windows for adduct matching */
        if ((w & 1) == 0) {
            double nl_mz = (m0->mono_mass + MASS_PROTON) - 18.010565 + 4.0;
            if (nl_mz >= win->mz_start && nl_mz < win->mz_start + (double)N_MZ_BINS * win->mz_step) {
                int bin = (int)((nl_mz - win->mz_start) / win->mz_step);
                if (bin >= 0 && bin < N_MZ_BINS) win->spectrum[bin] += 45.0;
            }
        }
        for (int b = 0; b < N_MZ_BINS; b++) {
            double jitter = ((double)(glorp_splitmix64(rng) & 0xFFULL) / 255.0 - 0.5) * 1.6;
            double v = win->spectrum[b] + jitter;
            win->spectrum[b] = (v > 0.0) ? v : 0.0;
        }
    }
}

/* Solve symmetric positive-definite linear system G * z = rhs via Cholesky; returns false if singular */
static bool solve_cholesky(double G[MAX_BASIS_COLS][MAX_BASIS_COLS], const double *rhs, double *z, int n) {
    double L[MAX_BASIS_COLS][MAX_BASIS_COLS];
    memset(L, 0, sizeof(L));

    for (int i = 0; i < n; i++) {
        for (int j = 0; j <= i; j++) {
            double s = G[i][j];
            for (int k = 0; k < j; k++) s -= L[i][k] * L[j][k];
            if (i == j) {
                if (s <= 1e-9) return false;
                L[i][j] = sqrt(s);
            } else {
                L[i][j] = s / L[j][j];
            }
        }
    }
    double y[MAX_BASIS_COLS];
    for (int i = 0; i < n; i++) {
        double s = rhs[i];
        for (int k = 0; k < i; k++) s -= L[i][k] * y[k];
        y[i] = s / L[i][i];
    }
    for (int i = n - 1; i >= 0; i--) {
        double s = y[i];
        for (int k = i + 1; k < n; k++) s -= L[k][i] * z[k];
        z[i] = s / L[i][i];
    }
    return true;
}

/* Lawson-Hanson Active-Set NNLS solver with Tikhonov regularization & Wasm 3.0 exception throw on singularity */
extern "C" int nnls_solve_window_raw(int win_id, double reg_lambda) {
    SpectralWindow *win = &g_ws->windows[win_id];
    int m = win->n_cols;

    /* Precompute Gram matrix G = A^T A + reg_lambda * I and c = A^T y using Relaxed-SIMD */
    double G[MAX_BASIS_COLS][MAX_BASIS_COLS];
    double c[MAX_BASIS_COLS];
    for (int i = 0; i < m; i++) {
        c[i] = dot_f64_relaxed(win->basis[i], win->spectrum, N_MZ_BINS);
        for (int j = i; j < m; j++) {
            double gij = dot_f64_relaxed(win->basis[i], win->basis[j], N_MZ_BINS);
            if (i == j) gij += reg_lambda;
            G[i][j] = gij;
            G[j][i] = gij;
        }
    }

    /* Check unregularized Gram condition when reg_lambda == 0 */
    if (reg_lambda == 0.0) {
        double test_z[MAX_BASIS_COLS];
        if (!solve_cholesky(G, c, test_z, m)) {
            /* Throws Wasm 3.0 $SingularSpectralGram exception caught by nnls_solve_guarded try_table */
            exn_throw_singular(win_id, 1);
        }
    }

    bool passive[MAX_BASIS_COLS];
    double x[MAX_BASIS_COLS];
    double w_grad[MAX_BASIS_COLS];
    for (int i = 0; i < m; i++) {
        passive[i] = false;
        x[i] = 0.0;
    }

    int iter = 0;
    while (iter < 60) {
        iter++;
        /* w_grad = A^T (y - A x) = c - G x */
        int best_t = -1;
        double best_w = 1e-6;
        for (int i = 0; i < m; i++) {
            double gx = 0.0;
            for (int j = 0; j < m; j++) gx += G[i][j] * x[j];
            w_grad[i] = c[i] - gx;
            if (!passive[i] && w_grad[i] > best_w) {
                best_w = w_grad[i];
                best_t = i;
            }
        }
        if (best_t < 0) break;
        passive[best_t] = true;

        /* Inner active-set loop */
        for (int inner = 0; inner < 30; inner++) {
            int p_idx[MAX_BASIS_COLS];
            int np = 0;
            for (int i = 0; i < m; i++) {
                if (passive[i]) p_idx[np++] = i;
            }
            if (np == 0) break;

            double G_sub[MAX_BASIS_COLS][MAX_BASIS_COLS];
            double rhs_sub[MAX_BASIS_COLS];
            double z_sub[MAX_BASIS_COLS];
            for (int r = 0; r < np; r++) {
                rhs_sub[r] = c[p_idx[r]];
                for (int k = 0; k < np; k++) {
                    G_sub[r][k] = G[p_idx[r]][p_idx[k]];
                }
            }
            if (!solve_cholesky(G_sub, rhs_sub, z_sub, np)) {
                exn_throw_singular(win_id, 2);
            }

            double z_full[MAX_BASIS_COLS];
            memset(z_full, 0, sizeof(z_full));
            bool all_pos = true;
            for (int r = 0; r < np; r++) {
                z_full[p_idx[r]] = z_sub[r];
                if (z_sub[r] <= 0.0) all_pos = false;
            }

            if (all_pos) {
                memcpy(x, z_full, sizeof(x));
                break;
            }

            double alpha = 1e18;
            for (int i = 0; i < m; i++) {
                if (passive[i] && z_full[i] <= 0.0) {
                    double denom = x[i] - z_full[i];
                    if (denom > 1e-12) {
                        double ratio = x[i] / denom;
                        if (ratio < alpha) alpha = ratio;
                    }
                }
            }
            if (alpha > 1.0) alpha = 1.0;
            for (int i = 0; i < m; i++) {
                if (passive[i]) {
                    x[i] += alpha * (z_full[i] - x[i]);
                    if (x[i] <= 1e-9) {
                        x[i] = 0.0;
                        passive[i] = false;
                    }
                }
            }
        }
    }

    /* Compute residual norm and scan residual peaks for neutral-loss adduct signatures */
    double res_sq = 0.0;
    int nl_hits = 0;
    for (int b = 0; b < N_MZ_BINS; b++) {
        double pred = 0.0;
        for (int i = 0; i < m; i++) pred += x[i] * win->basis[i][b];
        double diff = win->spectrum[b] - pred;
        res_sq += diff * diff;
        if (diff > 10.0) nl_hits++;
    }

    memcpy(win->solved_x, x, sizeof(x));
    win->residual_norm = sqrt(res_sq);
    win->neutral_loss_hits = nl_hits;
    win->used_regularization = (reg_lambda > 0.0);
    return iter;
}
