#include "tnf.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static inline double u01(uint64_t* st) {
    return (double)(glorp_splitmix64(st) >> 11) * (1.0 / 9007199254740992.0);
}

void init_tnf_lookup(uint8_t map256[256]) {
    int seen[256];
    for (int i = 0; i < 256; ++i) seen[i] = -1;

    uint8_t next_id = 0;
    for (int k = 0; k < 256; ++k) {
        if (seen[k] >= 0) {
            map256[k] = (uint8_t)seen[k];
            continue;
        }
        int b0 = (k >> 6) & 3;
        int b1 = (k >> 4) & 3;
        int b2 = (k >> 2) & 3;
        int b3 = k & 3;
        int rc = ((b3 ^ 3) << 6) | ((b2 ^ 3) << 4) | ((b1 ^ 3) << 2) | (b0 ^ 3);
        seen[k] = next_id;
        seen[rc] = next_id;
        map256[k] = next_id;
        ++next_id;
    }
}

static inline float hsum_f32x4(v128_t v) {
    v128_t s1 = wasm_f32x4_add(v, wasm_i32x4_shuffle(v, v, 2, 3, 0, 1));
    v128_t s2 = wasm_f32x4_add(s1, wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2));
    return wasm_f32x4_extract_lane(s2, 0);
}

void compute_tnf_vectors_simd(TnfWorkspace* ws, const uint8_t* contig_bufs, const int32_t* offsets) {
    for (int c = 0; c < NUM_CONTIGS; ++c) {
        uint32_t counts[TNF_DIM];
        memset(counts, 0, sizeof(counts));

        const uint8_t* seq = contig_bufs + offsets[c];
        int len = ws->contig_len[c];
        uint32_t kmer = 0;
        for (int i = 0; i < len; ++i) {
            kmer = ((kmer << 2) | (uint32_t)(seq[i] & 3u)) & 0xFFu;
            if (i >= 3) {
                ++counts[ws->map256[kmer]];
            }
        }

        // Laplace-smoothed Centered Log-Ratio (CLR) transformation
        double total = (double)(len - 3) + (double)TNF_DIM;
        double inv_total = 1.0 / total;
        float logs[TNF_DIM];
        double sum_log = 0.0;
        for (int d = 0; d < TNF_DIM; ++d) {
            double p = ((double)counts[d] + 1.0) * inv_total;
            double lp = log(p);
            logs[d] = (float)lp;
            sum_log += lp;
        }
        float mean_log = (float)(sum_log / (double)TNF_DIM);
        v128_t vmean = wasm_f32x4_splat(mean_log);

        // Center and compute squared L2 norm in SIMD128 (34 * 4 = 136 lanes)
        v128_t norm_acc = wasm_f32x4_splat(0.0f);
        for (int d = 0; d < TNF_DIM; d += 4) {
            v128_t v = wasm_f32x4_sub(wasm_v128_load(&logs[d]), vmean);
            wasm_v128_store(&ws->tnf_vecs[c][d], v);
            norm_acc = wasm_f32x4_add(norm_acc, wasm_f32x4_mul(v, v));
        }

        float norm2 = hsum_f32x4(norm_acc);
        float inv_norm = (norm2 > 1e-12f) ? (1.0f / sqrtf(norm2)) : 0.0f;
        v128_t vscale = wasm_f32x4_splat(inv_norm);
        for (int d = 0; d < TNF_DIM; d += 4) {
            v128_t v = wasm_v128_load(&ws->tnf_vecs[c][d]);
            wasm_v128_store(&ws->tnf_vecs[c][d], wasm_f32x4_mul(v, vscale));
        }
    }
}

void compute_cosine_matrix_simd(TnfWorkspace* ws) {
    memset(ws->sim_hist, 0, sizeof(ws->sim_hist));
    const v128_t vscale = wasm_f32x4_splat(4.0f);
    const v128_t vbias = wasm_f32x4_splat(4.0f);

    for (int i = 0; i < NUM_CONTIGS; ++i) {
        ws->sim_matrix[i][i] = 1.0f;
        for (int j = i + 1; j < NUM_CONTIGS; ++j) {
            v128_t acc0 = wasm_f32x4_splat(0.0f);
            v128_t acc1 = wasm_f32x4_splat(0.0f);
            for (int d = 0; d < TNF_DIM; d += 8) {
                v128_t a0 = wasm_v128_load(&ws->tnf_vecs[i][d]);
                v128_t b0 = wasm_v128_load(&ws->tnf_vecs[j][d]);
                v128_t a1 = wasm_v128_load(&ws->tnf_vecs[i][d + 4]);
                v128_t b1 = wasm_v128_load(&ws->tnf_vecs[j][d + 4]);
                acc0 = wasm_f32x4_add(acc0, wasm_f32x4_mul(a0, b0));
                acc1 = wasm_f32x4_add(acc1, wasm_f32x4_mul(a1, b1));
            }
            float dot = hsum_f32x4(wasm_f32x4_add(acc0, acc1));
            if (dot > 1.0f) dot = 1.0f;
            if (dot < -1.0f) dot = -1.0f;
            ws->sim_matrix[i][j] = dot;
            ws->sim_matrix[j][i] = dot;
        }
    }

    // Quantize upper-triangle cosine similarities into 8 histogram bins using trunc_sat_f32x4
    for (int i = 0; i < NUM_CONTIGS; ++i) {
        for (int j = i + 1; j + 3 < NUM_CONTIGS; j += 4) {
            v128_t s = wasm_v128_load(&ws->sim_matrix[i][j]);
            v128_t scaled = wasm_f32x4_add(wasm_f32x4_mul(s, vscale), vbias);
            v128_t bins = wasm_i32x4_trunc_sat_f32x4(scaled);
            int32_t b[4];
            wasm_v128_store(b, bins);
            for (int k = 0; k < 4; ++k) {
                int idx = b[k];
                if (idx < 0) idx = 0;
                if (idx > 7) idx = 7;
                ++ws->sim_hist[idx];
            }
        }
    }
}

void cluster_contigs_kmedoids(TnfWorkspace* ws, int max_iters) {
    // 1. K-means++ / farthest-first medoid initialization on cosine distance (1 - sim)
    int medoids[NUM_GENOMES];
    medoids[0] = 0; // start from longest/first contig
    for (int i = 1; i < NUM_CONTIGS; ++i) {
        if (ws->contig_len[i] > ws->contig_len[medoids[0]]) medoids[0] = i;
    }

    float min_dist[NUM_CONTIGS];
    for (int i = 0; i < NUM_CONTIGS; ++i) {
        min_dist[i] = 1.0f - ws->sim_matrix[i][medoids[0]];
    }
    for (int m = 1; m < NUM_GENOMES; ++m) {
        int best_c = 0;
        float best_d = -1.0f;
        for (int i = 0; i < NUM_CONTIGS; ++i) {
            if (min_dist[i] > best_d) {
                best_d = min_dist[i];
                best_c = i;
            }
        }
        medoids[m] = best_c;
        for (int i = 0; i < NUM_CONTIGS; ++i) {
            float d = 1.0f - ws->sim_matrix[i][best_c];
            if (d < min_dist[i]) min_dist[i] = d;
        }
    }

    // 2. Spherical K-means + medoid refinement weighted by contig length
    float centroids[NUM_GENOMES][TNF_DIM];
    for (int m = 0; m < NUM_GENOMES; ++m) {
        memcpy(centroids[m], ws->tnf_vecs[medoids[m]], sizeof(centroids[m]));
    }

    for (int it = 0; it < max_iters; ++it) {
        int changed = 0;
        for (int i = 0; i < NUM_CONTIGS; ++i) {
            int best_m = 0;
            float best_sim = -2.0f;
            for (int m = 0; m < NUM_GENOMES; ++m) {
                v128_t acc = wasm_f32x4_splat(0.0f);
                for (int d = 0; d < TNF_DIM; d += 4) {
                    v128_t va = wasm_v128_load(&ws->tnf_vecs[i][d]);
                    v128_t vc = wasm_v128_load(&centroids[m][d]);
                    acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vc));
                }
                float sim = hsum_f32x4(acc);
                if (sim > best_sim) {
                    best_sim = sim;
                    best_m = m;
                }
            }
            if (it == 0 || ws->pred_bin[i] != best_m) {
                ws->pred_bin[i] = best_m;
                changed = 1;
            }
        }
        if (!changed && it > 0) break;

        memset(centroids, 0, sizeof(centroids));
        for (int i = 0; i < NUM_CONTIGS; ++i) {
            int m = ws->pred_bin[i];
            float w = (float)ws->contig_len[i] * 0.001f;
            v128_t vw = wasm_f32x4_splat(w);
            for (int d = 0; d < TNF_DIM; d += 4) {
                v128_t vc = wasm_v128_load(&centroids[m][d]);
                v128_t va = wasm_v128_load(&ws->tnf_vecs[i][d]);
                wasm_v128_store(&centroids[m][d], wasm_f32x4_add(vc, wasm_f32x4_mul(vw, va)));
            }
        }
        for (int m = 0; m < NUM_GENOMES; ++m) {
            v128_t norm_acc = wasm_f32x4_splat(0.0f);
            for (int d = 0; d < TNF_DIM; d += 4) {
                v128_t vc = wasm_v128_load(&centroids[m][d]);
                norm_acc = wasm_f32x4_add(norm_acc, wasm_f32x4_mul(vc, vc));
            }
            float n2 = hsum_f32x4(norm_acc);
            float inv = (n2 > 1e-12f) ? (1.0f / sqrtf(n2)) : 0.0f;
            v128_t vinv = wasm_f32x4_splat(inv);
            for (int d = 0; d < TNF_DIM; d += 4) {
                v128_t vc = wasm_v128_load(&centroids[m][d]);
                wasm_v128_store(&centroids[m][d], wasm_f32x4_mul(vc, vinv));
            }
        }
    }

    // 3. Mean silhouette score & Adjusted Rand Index (ARI)
    double sil_sum = 0.0;
    for (int i = 0; i < NUM_CONTIGS; ++i) {
        double bin_sum[NUM_GENOMES] = {0};
        int bin_cnt[NUM_GENOMES] = {0};
        for (int j = 0; j < NUM_CONTIGS; ++j) {
            if (i == j) continue;
            int b = ws->pred_bin[j];
            bin_sum[b] += (double)(1.0f - ws->sim_matrix[i][j]);
            ++bin_cnt[b];
        }
        int own = ws->pred_bin[i];
        double a_i = (bin_cnt[own] > 0) ? (bin_sum[own] / (double)bin_cnt[own]) : 0.0;
        double b_i = 1e9;
        for (int m = 0; m < NUM_GENOMES; ++m) {
            if (m == own || bin_cnt[m] == 0) continue;
            double d = bin_sum[m] / (double)bin_cnt[m];
            if (d < b_i) b_i = d;
        }
        double denom = (a_i > b_i) ? a_i : b_i;
        if (denom > 1e-9) sil_sum += (b_i - a_i) / denom;
    }
    ws->mean_silhouette = sil_sum / (double)NUM_CONTIGS;

    int table[NUM_GENOMES][NUM_GENOMES];
    memset(table, 0, sizeof(table));
    int row_sum[NUM_GENOMES] = {0};
    int col_sum[NUM_GENOMES] = {0};
    for (int i = 0; i < NUM_CONTIGS; ++i) {
        int r = ws->true_bin[i];
        int c = ws->pred_bin[i];
        ++table[r][c];
        ++row_sum[r];
        ++col_sum[c];
    }
    double sum_ij = 0.0, sum_r = 0.0, sum_c = 0.0;
    for (int r = 0; r < NUM_GENOMES; ++r) {
        sum_r += 0.5 * (double)row_sum[r] * (double)(row_sum[r] - 1);
        sum_c += 0.5 * (double)col_sum[r] * (double)(col_sum[r] - 1);
        for (int c = 0; c < NUM_GENOMES; ++c) {
            sum_ij += 0.5 * (double)table[r][c] * (double)(table[r][c] - 1);
        }
    }
    double total_pairs = 0.5 * (double)NUM_CONTIGS * (double)(NUM_CONTIGS - 1);
    double expected_idx = (sum_r * sum_c) / total_pairs;
    double max_idx = 0.5 * (sum_r + sum_c);
    ws->ari_score = (max_idx - expected_idx > 1e-9) ? (sum_ij - expected_idx) / (max_idx - expected_idx) : 0.0;
}

TnfWorkspace* build_metagenome_contigs(uint64_t seed) {
    TnfWorkspace* ws = (TnfWorkspace*)glorp_calloc(1, sizeof(TnfWorkspace));
    init_tnf_lookup(ws->map256);

    // 6 microbial genomes with distinct GC% and Markov-2 tetranucleotide compositional signatures
    double markov[NUM_GENOMES][16][4];
    const double gc_targets[NUM_GENOMES] = {0.31, 0.42, 0.50, 0.57, 0.65, 0.72};

    for (int g = 0; g < NUM_GENOMES; ++g) {
        double gc = gc_targets[g];
        double at = 1.0 - gc;
        for (int ctx = 0; ctx < 16; ++ctx) {
            double w[4];
            w[0] = 0.5 * at * (0.65 + 0.70 * u01(&seed));
            w[1] = 0.5 * gc * (0.65 + 0.70 * u01(&seed));
            w[2] = 0.5 * gc * (0.65 + 0.70 * u01(&seed));
            w[3] = 0.5 * at * (0.65 + 0.70 * u01(&seed));
            double s = w[0] + w[1] + w[2] + w[3];
            double cdf = 0.0;
            for (int b = 0; b < 4; ++b) {
                cdf += w[b] / s;
                markov[g][ctx][b] = cdf;
            }
            markov[g][ctx][3] = 1.0;
        }
    }

    uint8_t* contig_buf = (uint8_t*)glorp_malloc((size_t)NUM_CONTIGS * (size_t)MAX_CONTIG_LEN);
    int32_t offsets[NUM_CONTIGS];
    int32_t cur_off = 0;

    for (int c = 0; c < NUM_CONTIGS; ++c) {
        int g = c % NUM_GENOMES;
        int len = 1400 + (int)(glorp_splitmix64(&seed) % 1700u);
        ws->contig_len[c] = len;
        ws->true_bin[c] = g;
        offsets[c] = cur_off;

        uint8_t* dst = contig_buf + cur_off;
        int ctx = (int)(glorp_splitmix64(&seed) & 15u);
        for (int i = 0; i < len; ++i) {
            double u = u01(&seed);
            uint8_t base = 3;
            for (int b = 0; b < 4; ++b) {
                if (u <= markov[g][ctx][b]) { base = (uint8_t)b; break; }
            }
            dst[i] = base;
            ctx = ((ctx << 2) | base) & 15;
        }
        cur_off += len;
    }

    compute_tnf_vectors_simd(ws, contig_buf, offsets);
    compute_cosine_matrix_simd(ws);
    cluster_contigs_kmedoids(ws, 15);
    return ws;
}
