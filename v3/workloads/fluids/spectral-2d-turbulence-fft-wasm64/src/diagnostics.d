module diagnostics;

import spectral_ops;
import rk4_solver;

extern (C) @nogc nothrow:

enum uint NBINS = N / 2;

struct TurbulenceDiagnostics {
    float energy;
    float enstrophy;
    float palinstrophy;
    float centroid_k;
    float[NBINS] spectrum_e;
}

void computeTurbulenceDiagnostics(
    const(SpectralContext)* ctx,
    const(KissCpx)* w_hat,
    TurbulenceDiagnostics* out_diag
) {
    for (uint b = 0; b < NBINS; b++) out_diag.spectrum_e[b] = 0.0f;

    double energy = 0.0;
    double enstrophy = 0.0;
    double palinstrophy = 0.0;
    double weighted_k = 0.0;

    // Parseval normalization: sum |f_hat|^2 / N^4
    enum double NORM = cast(double) INV_N2 * cast(double) INV_N2;

    for (uint i = 0; i < N2; i++) {
        float kk = ctx.k2[i];
        if (kk <= 0.0f || ctx.dealias_mask[i] == 0) continue;

        KissCpx wh = w_hat[i];
        double w2 = (cast(double) wh.r * cast(double) wh.r + cast(double) wh.i * cast(double) wh.i) * NORM;
        double e_mode = 0.5 * w2 * cast(double) ctx.inv_k2[i];
        double z_mode = 0.5 * w2;
        double p_mode = 0.5 * w2 * cast(double) kk;

        energy += e_mode;
        enstrophy += z_mode;
        palinstrophy += p_mode;

        double kmag = d_sqrt(cast(double) kk);
        weighted_k += kmag * e_mode;

        uint bin = cast(uint) (kmag + 0.5);
        if (bin < NBINS) {
            out_diag.spectrum_e[bin] += cast(float) e_mode;
        }
    }

    out_diag.energy = cast(float) energy;
    out_diag.enstrophy = cast(float) enstrophy;
    out_diag.palinstrophy = cast(float) palinstrophy;
    out_diag.centroid_k = (energy > 1e-12) ? cast(float) (weighted_k / energy) : 0.0f;
}
