#include "tcr.h"
#include "glorp_shim.h"
#include <string.h>

static const TcrVGene V_GENES[8] = {
    { "TRBV2*01",    "TTCTGTGCCAGC", 12 },
    { "TRBV5-1*01",  "CTCTGTGCCAGC", 12 },
    { "TRBV6-5*01",  "TACTGTGCCAGC", 12 },
    { "TRBV7-2*01",  "TTCTGTGCCAGT", 12 },
    { "TRBV9*01",    "TTCTGTGCCAGA", 12 },
    { "TRBV12-3*01", "TTCTGCGCCAGC", 12 },
    { "TRBV19*01",   "ATCTGTGCCAGT", 12 },
    { "TRBV20-1*01", "TACTGCAGTGCT", 12 },
};

static const TcrDGene D_GENES[4] = {
    { "TRBD1*01", "GGGACAGGGGGC",     12 },
    { "TRBD2*01", "GGGACTAGCGGGGGGG", 16 },
    { "TRBD2*02", "GGGACTAGCGGGAGGG", 16 },
    { "TRBD1*02", "GGGACAGGGGGT",     12 },
};

static const TcrJGene J_GENES[8] = {
    { "TRBJ1-1*01", "TTTGGACAAGGA", 12 },
    { "TRBJ1-2*01", "TTCGGTTCGGGG", 12 },
    { "TRBJ1-5*01", "TTTGGAGATGGG", 12 },
    { "TRBJ2-1*01", "TTCGGGCCAGGC", 12 },
    { "TRBJ2-3*01", "TTTGGCCCAGGC", 12 },
    { "TRBJ2-5*01", "TTCGGGCCAGGA", 12 },
    { "TRBJ2-7*01", "TTCGGACCGGGC", 12 },
    { "TRBJ2-2*01", "TTCGGCTCGGGG", 12 },
};

static inline int base_idx(char c) {
    switch (c) {
        case 'T': case 't': return 0;
        case 'C': case 'c': return 1;
        case 'A': case 'a': return 2;
        case 'G': case 'g': return 3;
        default: return -1;
    }
}

/* Standard NCBI translation table 1 indexed as T=0, C=1, A=2, G=3 */
static const char CODON_TABLE[65] =
    "FFLLSSSSYY**CC*W"
    "LLLLPPPPHHQQRRRR"
    "IIIMTTTTNNKKSSRR"
    "VVVVAAAADDEEGGGG";

char tcr_translate_codon(char a, char b, char c) {
    int ia = base_idx(a);
    int ib = base_idx(b);
    int ic = base_idx(c);
    if (ia < 0 || ib < 0 || ic < 0) return 'X';
    return CODON_TABLE[(ia << 4) | (ib << 2) | ic];
}

int32_t tcr_translate_codon_frame(const char *nt, int32_t nt_len, char *aa_out) {
    int32_t n_aa = 0;
    for (int32_t i = 0; i + 2 < nt_len && n_aa < 35; i += 3) {
        aa_out[n_aa++] = tcr_translate_codon(nt[i], nt[i + 1], nt[i + 2]);
    }
    aa_out[n_aa] = '\0';
    return n_aa;
}

void tcr_reverse_complement(const char *src, char *dst, size_t len) {
    for (size_t i = 0; i < len; i++) {
        char c = src[len - 1 - i];
        switch (c) {
            case 'A': dst[i] = 'T'; break;
            case 'T': dst[i] = 'A'; break;
            case 'C': dst[i] = 'G'; break;
            case 'G': dst[i] = 'C'; break;
            default:  dst[i] = 'N'; break;
        }
    }
    dst[len] = '\0';
}

static uint8_t match_v_anchor(const char *seq, int32_t cys_pos) {
    /* Compare 12-nt germline anchor ending at cys_pos + 3 (where Cys104 ends) */
    int32_t anchor_end = cys_pos + 3;
    int32_t best_id = 0;
    int32_t best_score = -1;
    for (int32_t v = 0; v < 8; v++) {
        int32_t len = V_GENES[v].tail_len;
        int32_t start = anchor_end - len;
        if (start < 0) continue;
        int32_t score = 0;
        for (int32_t k = 0; k < len; k++) {
            if (seq[start + k] == V_GENES[v].tail_nt[k]) score += 2;
            else score -= 1;
        }
        if (score > best_score) {
            best_score = score;
            best_id = v;
        }
    }
    return (uint8_t)best_id;
}

static uint8_t match_j_anchor(const char *seq, int32_t seq_len, int32_t fg_pos) {
    int32_t best_id = 0;
    int32_t best_score = -1;
    for (int32_t j = 0; j < 8; j++) {
        int32_t len = J_GENES[j].head_len;
        if (fg_pos + len > seq_len) continue;
        int32_t score = 0;
        for (int32_t k = 0; k < len; k++) {
            if (seq[fg_pos + k] == J_GENES[j].head_nt[k]) score += 2;
            else score -= 1;
        }
        if (score > best_score) {
            best_score = score;
            best_id = j;
        }
    }
    return (uint8_t)best_id;
}

/* Ungapped local micro-alignment of D germline segments across NDN junction */
static void match_d_microalign(const char *ndn, int32_t ndn_len, uint8_t *d_id_out, uint8_t *d_score_out) {
    uint8_t best_d = 0;
    int32_t best_score = 0;
    for (uint8_t d = 0; d < 4; d++) {
        const char *ds = D_GENES[d].seq_nt;
        int32_t dl = D_GENES[d].len;
        for (int32_t off_n = 0; off_n < ndn_len; off_n++) {
            for (int32_t off_d = 0; off_d < dl; off_d++) {
                int32_t cur = 0;
                int32_t max_k = ndn_len - off_n;
                if (dl - off_d < max_k) max_k = dl - off_d;
                for (int32_t k = 0; k < max_k; k++) {
                    cur += (ndn[off_n + k] == ds[off_d + k]) ? 3 : -2;
                    if (cur < 0) cur = 0;
                    if (cur > best_score) {
                        best_score = cur;
                        best_d = d;
                    }
                }
            }
        }
    }
    *d_id_out = best_d;
    *d_score_out = (uint8_t)(best_score > 255 ? 255 : best_score);
}

void tcr_annotate_read(const char *read_nt, size_t read_len, TcrAnnotation *out) {
    memset(out, 0, sizeof(*out));
    char *rc_buf = (char *)glorp_malloc(read_len + 1);
    const char *active = read_nt;

    int32_t packed = cdr3_scan_cys_fg_hinted(read_nt, (int32_t)read_len);
    if (packed < 0) {
        tcr_reverse_complement(read_nt, rc_buf, read_len);
        packed = cdr3_scan_cys_fg_hinted(rc_buf, (int32_t)read_len);
        if (packed >= 0) {
            active = rc_buf;
            out->flags |= TCR_FLAG_REV_COMP;
        }
    }

    if (packed < 0) {
        out->flags |= TCR_FLAG_NO_ANCHOR;
        glorp_free(rc_buf);
        return;
    }

    int32_t cys_pos = (packed >> 16) & 0xFFFF;
    int32_t fg_pos = packed & 0xFFFF;
    /* IMGT CDR3 spans from Cys104 start through Phe118 codon inclusive */
    int32_t cdr3_end = fg_pos + 3;
    int32_t cdr3_nt_len = cdr3_end - cys_pos;

    out->v_id = match_v_anchor(active, cys_pos);
    out->j_id = match_j_anchor(active, (int32_t)read_len, fg_pos);
    out->cdr3_nt_len = (uint16_t)cdr3_nt_len;

    if (cdr3_nt_len > 12) {
        match_d_microalign(active + cys_pos + 6, cdr3_nt_len - 12, &out->d_id, &out->d_score);
    }

    if ((cdr3_nt_len % 3) != 0) {
        out->flags |= TCR_FLAG_FRAMESHIFT;
    }

    int32_t aa_len = tcr_translate_codon_frame(active + cys_pos, cdr3_nt_len, out->cdr3_aa);
    out->cdr3_aa_len = (uint16_t)aa_len;

    int has_stop = 0;
    for (int32_t i = 0; i < aa_len; i++) {
        if (out->cdr3_aa[i] == '*') {
            has_stop = 1;
            break;
        }
    }
    if (has_stop) {
        out->flags |= TCR_FLAG_STOP_CODON;
    }

    if (!(out->flags & (TCR_FLAG_FRAMESHIFT | TCR_FLAG_STOP_CODON)) &&
        aa_len >= 6 && out->cdr3_aa[0] == 'C' && out->cdr3_aa[aa_len - 1] == 'F') {
        out->flags |= TCR_FLAG_PRODUCTIVE;
    }

    glorp_free(rc_buf);
}
