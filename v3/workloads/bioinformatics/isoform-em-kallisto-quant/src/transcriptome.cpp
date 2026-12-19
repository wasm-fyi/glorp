#include "kallisto.hpp"
#include "lz4.h"
#include <math.h>
#include <string.h>

static inline double rand_u01(uint64_t *rng) {
    return (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
}

static inline double rand_norm(uint64_t *rng) {
    double u1 = (double)((glorp_splitmix64(rng) >> 11) + 1ULL) * (1.0 / 9007199254740993.0);
    double u2 = rand_u01(rng);
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
}

static inline char base_char(uint64_t v) {
    static const char BASES[4] = { 'A', 'C', 'G', 'T' };
    return BASES[v & 3ULL];
}

static inline char comp_char(char c) {
    switch (c) {
        case 'A': return 'T';
        case 'T': return 'A';
        case 'C': return 'G';
        case 'G': return 'C';
        default:  return 'N';
    }
}

TranscriptomeData *build_transcriptome_and_reads(uint64_t *rng) {
    TranscriptomeData *td = (TranscriptomeData *)glorp_calloc(1, sizeof(TranscriptomeData));
    td->txs = (Transcript *)glorp_malloc((size_t)(N_GENES * 6) * sizeof(Transcript));

    /* Temporary raw transcript sequence buffer prior to LZ4 compression check */
    const uint32_t max_pool = 650000u;
    char *raw_pool = (char *)glorp_malloc(max_pool);
    uint32_t pool_pos = 0;

    char exon_buf[8][160];
    int exon_len[8];

    double tpm_sum = 0.0;
    for (int g = 0; g < N_GENES; g++) {
        /* Build 8 exons per gene: shared constitutive exons + mutually-exclusive/cassette exons */
        int n_ex = 8;
        for (int e = 0; e < n_ex; e++) {
            int el = 95 + (int)(glorp_splitmix64(rng) % 55ULL);
            exon_len[e] = el;
            for (int k = 0; k < el; k++) {
                exon_buf[e][k] = base_char(glorp_splitmix64(rng));
            }
        }

        int n_iso = 3 + (g % 3); /* 3 to 5 isoforms per gene */
        for (int iso = 0; iso < n_iso; iso++) {
            Transcript &tx = td->txs[td->n_tx];
            tx.id = (uint16_t)td->n_tx;
            tx.gene_id = (uint16_t)g;
            tx.seq_off = pool_pos;

            int gc_cnt = 0;
            uint32_t tlen = 0;
            for (int e = 0; e < n_ex; e++) {
                /* Constitutive backbone: exons 0, 6, 7; isoform-distinguishing exons 1..5 */
                if (e == 1 && iso != 0 && iso != 1) continue;
                if (e == 2 && iso != 1 && iso != 2) continue;
                if (e == 3 && iso != 2 && iso != 3) continue;
                if (e == 4 && iso != 3 && iso != 4) continue;
                if (e == 5 && iso != 4 && iso != 0) continue;
                int len = exon_len[e];
                if (pool_pos + tlen + (uint32_t)len >= max_pool) __builtin_trap();
                memcpy(raw_pool + pool_pos + tlen, exon_buf[e], (size_t)len);
                for (int k = 0; k < len; k++) {
                    char c = exon_buf[e][k];
                    if (c == 'C' || c == 'G') gc_cnt++;
                }
                tlen += (uint32_t)len;
            }
            tx.seq_len = (uint16_t)tlen;
            tx.gc_frac = (float)gc_cnt / (float)tlen;
            /* Log-normal transcript expression */
            double lv = exp(1.35 * rand_norm(rng));
            tx.true_tpm = (float)lv;
            tpm_sum += lv;

            pool_pos += tlen;
            td->n_tx++;
        }
    }

    /* Normalize ground-truth TPMs to sum to 1,000,000 */
    double tpm_scale = 1000000.0 / tpm_sum;
    double *cdf = (double *)glorp_malloc((size_t)td->n_tx * sizeof(double));
    double cum = 0.0;
    for (int t = 0; t < td->n_tx; t++) {
        td->txs[t].true_tpm = (float)(td->txs[t].true_tpm * tpm_scale);
        /* Sampling probability proportional to TPM * effective_length */
        double eff = (double)td->txs[t].seq_len - 170.0;
        if (eff < 25.0) eff = 25.0;
        cum += (double)td->txs[t].true_tpm * eff;
        cdf[t] = cum;
    }
    for (int t = 0; t < td->n_tx; t++) cdf[t] /= cum;

    /* LZ4 compress & decompress transcriptome sequence pool (verifying index storage) */
    int max_lz4 = LZ4_compressBound((int)pool_pos);
    char *lz4_buf = (char *)glorp_malloc((size_t)max_lz4);
    int comp_sz = LZ4_compress_default(raw_pool, lz4_buf, (int)pool_pos, max_lz4);
    td->seq_pool = (char *)glorp_malloc(pool_pos);
    int dec_sz = LZ4_decompress_safe(lz4_buf, td->seq_pool, comp_sz, (int)pool_pos);
    if (comp_sz <= 0 || dec_sz != (int)pool_pos) __builtin_trap();
    td->seq_pool_len = pool_pos;
    td->lz4_comp_bytes = (uint32_t)comp_sz;

    glorp_free(raw_pool);
    glorp_free(lz4_buf);

    /* Sample N_FRAGMENTS paired-end RNA-seq fragments with N(180, 24^2) insert length */
    td->reads = (ReadFragment *)glorp_malloc((size_t)N_FRAGMENTS * sizeof(ReadFragment));
    td->n_reads = N_FRAGMENTS;

    for (int r = 0; r < N_FRAGMENTS; r++) {
        double u = rand_u01(rng);
        int lo = 0, hi = td->n_tx - 1;
        while (lo < hi) {
            int mid = (lo + hi) >> 1;
            if (cdf[mid] < u) lo = mid + 1;
            else hi = mid;
        }
        int tid = lo;
        const Transcript &tx = td->txs[tid];
        const char *seq = td->seq_pool + tx.seq_off;

        int flen = (int)(180.0 + 24.0 * rand_norm(rng) + 0.5);
        if (flen < READ_LEN + 8) flen = READ_LEN + 8;
        if (flen > (int)tx.seq_len) flen = (int)tx.seq_len;

        int max_start = (int)tx.seq_len - flen;
        int start = (max_start > 0) ? (int)(glorp_splitmix64(rng) % (uint64_t)(max_start + 1)) : 0;

        ReadFragment &rf = td->reads[r];
        rf.true_tx = (uint16_t)tid;
        rf.frag_len = (uint16_t)flen;

        for (int i = 0; i < READ_LEN; i++) {
            char b1 = seq[start + i];
            if ((glorp_splitmix64(rng) % 250ULL) == 0ULL) {
                b1 = base_char(glorp_splitmix64(rng));
            }
            rf.r1[i] = b1;

            int r2_pos = start + flen - 1 - i;
            char b2 = comp_char(seq[r2_pos]);
            if ((glorp_splitmix64(rng) % 250ULL) == 0ULL) {
                b2 = base_char(glorp_splitmix64(rng));
            }
            rf.r2[i] = b2;
        }
    }

    glorp_free(cdf);
    return td;
}
