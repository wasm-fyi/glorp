#include "kallisto.hpp"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static inline int base_2bit(char c) {
    switch (c) {
        case 'A': return 0;
        case 'C': return 1;
        case 'G': return 2;
        case 'T': return 3;
        default:  return -1;
    }
}

static inline char rc_base(char c) {
    switch (c) {
        case 'A': return 'T';
        case 'T': return 'A';
        case 'C': return 'G';
        case 'G': return 'C';
        default:  return 'N';
    }
}

static inline uint64_t encode_kmer(const char *s) {
    uint64_t k = 0;
    for (int i = 0; i < KMER_LEN; i++) {
        int b = base_2bit(s[i]);
        if (b < 0) return UINT64_MAX;
        k = (k << 2) | (uint64_t)b;
    }
    return k;
}

/* Open-addressed k-mer -> EC head index hash table */
struct KmerSlot {
    uint64_t kmer;
    int32_t list_idx; /* -1 if empty */
};

/* Dynamic pool of (tx_id, next) linked-list nodes per unique k-mer during indexing */
struct TxNode {
    uint16_t tx_id;
    int32_t next;
};

static inline uint32_t hash_kmer(uint64_t k) {
    k ^= k >> 33;
    k *= 0xff51afd7ed558ccdULL;
    k ^= k >> 33;
    return (uint32_t)k;
}

static int intersect_sorted(const uint16_t *a, int na, const uint16_t *b, int nb, uint16_t *out) {
    int i = 0, j = 0, k = 0;
    while (i < na && j < nb) {
        if (a[i] == b[j]) {
            out[k++] = a[i];
            i++;
            j++;
        } else if (a[i] < b[j]) {
            i++;
        } else {
            j++;
        }
    }
    return k;
}

static int extract_sorted_list(const TxNode *nodes, int32_t head, uint16_t *out, int max_out) {
    int n = 0;
    for (int32_t cur = head; cur >= 0 && n < max_out; cur = nodes[cur].next) {
        uint16_t v = nodes[cur].tx_id;
        /* Avoid duplicate transcript IDs in the same k-mer */
        bool dup = false;
        for (int i = 0; i < n; i++) {
            if (out[i] == v) { dup = true; break; }
        }
        if (!dup) out[n++] = v;
    }
    for (int i = 1; i < n; i++) {
        uint16_t key = out[i];
        int j = i - 1;
        while (j >= 0 && out[j] > key) {
            out[j + 1] = out[j];
            j--;
        }
        out[j + 1] = key;
    }
    return n;
}

/* Equivalence class interning hash table */
struct EcBucket {
    uint64_t hash;
    int32_t ec_id;
};

EcMatrix *pseudoalign_reads(const TranscriptomeData *td) {
    /* 1. Index all transcriptome 15-mers into open-addressed hash table */
    const uint32_t ht_cap = 131072u; /* power of 2 */
    const uint32_t ht_mask = ht_cap - 1u;
    KmerSlot *ht = (KmerSlot *)glorp_malloc((size_t)ht_cap * sizeof(KmerSlot));
    for (uint32_t i = 0; i < ht_cap; i++) {
        ht[i].kmer = UINT64_MAX;
        ht[i].list_idx = -1;
    }

    const uint32_t max_nodes = 300000u;
    TxNode *nodes = (TxNode *)glorp_malloc((size_t)max_nodes * sizeof(TxNode));
    uint32_t node_cnt = 0;

    for (int t = 0; t < td->n_tx; t++) {
        const Transcript &tx = td->txs[t];
        const char *seq = td->seq_pool + tx.seq_off;
        int limit = (int)tx.seq_len - KMER_LEN;
        for (int p = 0; p <= limit; p++) {
            uint64_t km = encode_kmer(seq + p);
            if (km == UINT64_MAX) continue;
            uint32_t idx = hash_kmer(km) & ht_mask;
            while (ht[idx].list_idx >= 0 && ht[idx].kmer != km) {
                idx = (idx + 1u) & ht_mask;
            }
            if (ht[idx].list_idx < 0) {
                ht[idx].kmer = km;
            }
            if (node_cnt >= max_nodes) __builtin_trap();
            nodes[node_cnt].tx_id = (uint16_t)t;
            nodes[node_cnt].next = ht[idx].list_idx;
            ht[idx].list_idx = (int32_t)node_cnt;
            node_cnt++;
        }
    }

    /* 2. Pseudoalign paired-end reads and intern Equivalence Classes */
    const int max_ecs = 2048;
    const uint32_t ec_ht_cap = 4096u;
    const uint32_t ec_ht_mask = ec_ht_cap - 1u;
    EcBucket *ec_ht = (EcBucket *)glorp_malloc((size_t)ec_ht_cap * sizeof(EcBucket));
    for (uint32_t i = 0; i < ec_ht_cap; i++) ec_ht[i].ec_id = -1;

    uint32_t *ec_row_ptr = (uint32_t *)glorp_malloc((size_t)(max_ecs + 1) * sizeof(uint32_t));
    uint16_t *ec_tx_ids  = (uint16_t *)glorp_malloc((size_t)(max_ecs * 12) * sizeof(uint16_t));
    uint32_t *ec_counts  = (uint32_t *)glorp_calloc((size_t)max_ecs, sizeof(uint32_t));
    int n_ecs = 0;
    uint32_t tx_pool_used = 0;
    ec_row_ptr[0] = 0;

    uint32_t total_mapped = 0;
    uint32_t unique_mapped = 0;
    double uniq_flen_sum = 0.0;
    double uniq_flen_sq = 0.0;

    uint16_t cur_set[64], tmp_set[64], out_set[64];
    char r2_rc[READ_LEN];

    for (int r = 0; r < td->n_reads; r++) {
        const ReadFragment &rf = td->reads[r];
        for (int i = 0; i < READ_LEN; i++) {
            r2_rc[i] = rc_base(rf.r2[READ_LEN - 1 - i]);
        }

        int cur_n = -1;
        /* Intersect k-mers from R1 and reverse-complemented R2 (step=3 for speed + error resilience) */
        const char *mates[2] = { rf.r1, r2_rc };
        for (int m = 0; m < 2; m++) {
            for (int p = 0; p + KMER_LEN <= READ_LEN; p += 3) {
                uint64_t km = encode_kmer(mates[m] + p);
                if (km == UINT64_MAX) continue;
                uint32_t idx = hash_kmer(km) & ht_mask;
                while (ht[idx].list_idx >= 0 && ht[idx].kmer != km) {
                    idx = (idx + 1u) & ht_mask;
                }
                if (ht[idx].list_idx < 0) continue;

                int tmp_n = extract_sorted_list(nodes, ht[idx].list_idx, tmp_set, 64);
                if (tmp_n == 0) continue;
                if (cur_n < 0) {
                    memcpy(cur_set, tmp_set, (size_t)tmp_n * sizeof(uint16_t));
                    cur_n = tmp_n;
                } else {
                    int inter_n = intersect_sorted(cur_set, cur_n, tmp_set, tmp_n, out_set);
                    if (inter_n > 0) {
                        memcpy(cur_set, out_set, (size_t)inter_n * sizeof(uint16_t));
                        cur_n = inter_n;
                    }
                    /* If a single sequencing error causes disjoint k-mer, skip that k-mer */
                }
            }
        }

        if (cur_n <= 0) continue;
        total_mapped++;
        if (cur_n == 1) {
            unique_mapped++;
            double fl = (double)rf.frag_len;
            uniq_flen_sum += fl;
            uniq_flen_sq += fl * fl;
        }

        /* Intern sorted Equivalence Class cur_set[0..cur_n) */
        uint64_t eh = XXH64(cur_set, (size_t)cur_n * sizeof(uint16_t), 0xEC422026ULL);
        uint32_t slot = (uint32_t)eh & ec_ht_mask;
        int found_ec = -1;
        while (ec_ht[slot].ec_id >= 0) {
            int eid = ec_ht[slot].ec_id;
            uint32_t rs = ec_row_ptr[eid];
            uint32_t re = ec_row_ptr[eid + 1];
            if (ec_ht[slot].hash == eh && (int)(re - rs) == cur_n &&
                memcmp(ec_tx_ids + rs, cur_set, (size_t)cur_n * sizeof(uint16_t)) == 0) {
                found_ec = eid;
                break;
            }
            slot = (slot + 1u) & ec_ht_mask;
        }

        if (found_ec < 0) {
            if (n_ecs >= max_ecs || tx_pool_used + (uint32_t)cur_n > (uint32_t)(max_ecs * 12)) {
                break;
            }
            found_ec = n_ecs++;
            memcpy(ec_tx_ids + tx_pool_used, cur_set, (size_t)cur_n * sizeof(uint16_t));
            tx_pool_used += (uint32_t)cur_n;
            ec_row_ptr[n_ecs] = tx_pool_used;
            ec_ht[slot].hash = eh;
            ec_ht[slot].ec_id = found_ec;
        }
        ec_counts[found_ec]++;
    }

    glorp_free(ht);
    glorp_free(nodes);
    glorp_free(ec_ht);

    EcMatrix *mat = (EcMatrix *)glorp_calloc(1, sizeof(EcMatrix));
    mat->n_ecs = n_ecs;
    mat->ec_row_ptr = ec_row_ptr;
    mat->ec_tx_ids = ec_tx_ids;
    mat->ec_counts = ec_counts;
    mat->total_mapped = total_mapped;
    mat->unique_mapped = unique_mapped;
    if (unique_mapped > 1) {
        double mu = uniq_flen_sum / (double)unique_mapped;
        double var = (uniq_flen_sq / (double)unique_mapped) - mu * mu;
        mat->mean_frag_len = mu;
        mat->sd_frag_len = sqrt(var > 1.0 ? var : 1.0);
    } else {
        mat->mean_frag_len = 180.0;
        mat->sd_frag_len = 24.0;
    }
    return mat;
}
