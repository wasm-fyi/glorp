#include "metabolomics.hpp"
#include "xxhash.h"
#include <math.h>

MetabolomicsWorkspace *g_ws = nullptr;

static inline int32_t quant_i32(double v, double scale) {
    if (!isfinite(v)) return 0;
    double x = v * scale;
    if (x > 2000000000.0) x = 2000000000.0;
    if (x < -2000000000.0) x = -2000000000.0;
    return (int32_t)x;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    exn_reset_stats();

    uint64_t rng = 0x13C15A02026CAFEULL;
    g_ws = build_metabolomics_workspace(&rng);
    synthesize_lcms_windows(g_ws, &rng);

    int total_iters = 0;
    int nl_total = 0;
    for (int w = 0; w < g_ws->n_windows; w++) {
        /* Executes through Wasm 3.0 try_table exception handler */
        total_iters += nnls_solve_guarded(w);
        nl_total += g_ws->windows[w].neutral_loss_hits;
    }

    int fallbacks = exn_get_fallbacks();
    if (fallbacks < 2 || g_ws->json_records_parsed != MAX_METABOLITES || total_iters <= 0) {
        __builtin_trap();
    }

    int32_t hdr[5] = {
        (int32_t)g_ws->json_records_parsed,
        g_ws->n_windows,
        total_iters,
        fallbacks,
        nl_total,
    };
    uint64_t h = XXH64(hdr, sizeof(hdr), 0x13C15A0ULL);

    for (int m = 0; m < g_ws->n_metabs; m++) {
        const MetaboliteSpec &sp = g_ws->metabs[m];
        int32_t mw[6] = {
            quant_i32(sp.mono_mass, 100000.0),
            quant_i32(sp.kendrick_md, 1000000.0),
            quant_i32(sp.mid_nat[1], 1000000.0),
            quant_i32(sp.mid_c13[2], 1000000.0),
            quant_i32(sp.mid_n15[1], 1000000.0),
            (int32_t)sp.id,
        };
        h = XXH64(mw, sizeof(mw), h);
    }

    for (int w = 0; w < g_ws->n_windows; w++) {
        const SpectralWindow &win = g_ws->windows[w];
        int32_t r = quant_i32(win.residual_norm, 10000.0);
        h = XXH64(&r, sizeof(r), h);
        for (int c = 0; c < win.n_cols; c++) {
            int32_t xc = quant_i32(win.solved_x[c], 1000.0);
            h = XXH64(&xc, sizeof(xc), h);
        }
    }

    return h;
}
