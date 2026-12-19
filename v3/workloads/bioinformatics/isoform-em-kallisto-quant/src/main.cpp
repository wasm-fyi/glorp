#include "kallisto.hpp"
#include "xxhash.h"
#include <math.h>

static inline int32_t quant_i32(double v, double scale) {
    if (!isfinite(v)) return 0;
    double x = v * scale;
    if (x > 2000000000.0) x = 2000000000.0;
    if (x < -2000000000.0) x = -2000000000.0;
    return (int32_t)x;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t rng = 0xCA11157020269E37ULL;
    TranscriptomeData *td = build_transcriptome_and_reads(&rng);
    EcMatrix *ec = pseudoalign_reads(td);
    QuantResult *qr = run_kallisto_em_and_bootstrap(td, ec, &rng);

    /* Validate pseudoalignment rate, EM convergence, and TPM correlation */
    if (ec->total_mapped < (uint32_t)(td->n_reads * 80 / 100) ||
        ec->n_ecs < 50 ||
        qr->pearson_tpm_r < 0.70) {
        __builtin_trap();
    }

    int32_t hdr[8] = {
        td->n_tx,
        (int32_t)td->lz4_comp_bytes,
        ec->n_ecs,
        (int32_t)ec->total_mapped,
        (int32_t)ec->unique_mapped,
        qr->em_iters,
        quant_i32(qr->final_ll, 100.0),
        quant_i32(qr->pearson_tpm_r, 100000.0),
    };
    uint64_t h = XXH64(hdr, sizeof(hdr), 0xCA111570ULL);

    for (int t = 0; t < td->n_tx; t++) {
        int32_t row[4] = {
            quant_i32(qr->est_counts[t], 1000.0),
            quant_i32(qr->tpm[t], 100.0),
            quant_i32(qr->boot_tpm_mean[t], 100.0),
            quant_i32(qr->boot_tpm_sd[t], 100.0),
        };
        h = XXH64(row, sizeof(row), h);
    }

    return h;
}
