#include "bwt.hpp"
#include "glorp_shim.h"

namespace bwt {

static uint32_t compute_mtf_zero_runs(const uint8_t* bwt, size_t n) {
    uint8_t mtf_list[256];
    for (size_t i = 0; i < 256; ++i) {
        mtf_list[i] = static_cast<uint8_t>(i);
    }
    uint32_t zero_runs = 0;
    bool in_zero_run = false;
    for (size_t i = 0; i < n; ++i) {
        uint8_t target = bwt[i];
        uint8_t pos = 0;
        while (mtf_list[pos] != target) {
            ++pos;
        }
        if (pos == 0) {
            if (!in_zero_run) {
                ++zero_runs;
                in_zero_run = true;
            }
        } else {
            in_zero_run = false;
            for (uint8_t j = pos; j > 0; --j) {
                mtf_list[j] = mtf_list[j - 1];
            }
            mtf_list[0] = target;
        }
    }
    return zero_runs;
}

bool build_cyclic_sa_doubling(const uint8_t* text, size_t n, uint32_t* out_sa) {
    if (!text || !out_sa || n == 0) return false;
    if (n == 1) {
        out_sa[0] = 0;
        return true;
    }

    size_t alpha = 256;
    size_t cnt_cap = n > alpha ? n : alpha;

    uint32_t* rank = static_cast<uint32_t*>(glorp_malloc(n * sizeof(uint32_t)));
    uint32_t* tmp_sa = static_cast<uint32_t*>(glorp_malloc(n * sizeof(uint32_t)));
    uint32_t* tmp_rank = static_cast<uint32_t*>(glorp_malloc(n * sizeof(uint32_t)));
    uint32_t* cnt = static_cast<uint32_t*>(glorp_malloc(cnt_cap * sizeof(uint32_t)));
    if (!rank || !tmp_sa || !tmp_rank || !cnt) {
        glorp_free(rank);
        glorp_free(tmp_sa);
        glorp_free(tmp_rank);
        glorp_free(cnt);
        return false;
    }

    // Initial counting sort on single characters (k = 0)
    for (size_t i = 0; i < alpha; ++i) cnt[i] = 0;
    for (size_t i = 0; i < n; ++i) ++cnt[text[i]];
    for (size_t i = 1; i < alpha; ++i) cnt[i] += cnt[i - 1];
    for (size_t i = n; i > 0; --i) {
        size_t idx = i - 1;
        out_sa[--cnt[text[idx]]] = static_cast<uint32_t>(idx);
    }

    rank[out_sa[0]] = 0;
    uint32_t classes = 1;
    for (size_t i = 1; i < n; ++i) {
        if (text[out_sa[i]] != text[out_sa[i - 1]]) {
            ++classes;
        }
        rank[out_sa[i]] = classes - 1;
    }

    // O(n log n) prefix-doubling passes for cyclic shifts of length 2^(step+1)
    for (size_t h = 1; h < n && classes < n; h <<= 1) {
        for (size_t i = 0; i < n; ++i) {
            uint32_t prev = out_sa[i];
            if (prev >= h) {
                tmp_sa[i] = prev - static_cast<uint32_t>(h);
            } else {
                tmp_sa[i] = static_cast<uint32_t>(n + prev - h);
            }
        }

        for (uint32_t i = 0; i < classes; ++i) cnt[i] = 0;
        for (size_t i = 0; i < n; ++i) ++cnt[rank[tmp_sa[i]]];
        for (uint32_t i = 1; i < classes; ++i) cnt[i] += cnt[i - 1];
        for (size_t i = n; i > 0; --i) {
            uint32_t pos = tmp_sa[i - 1];
            out_sa[--cnt[rank[pos]]] = pos;
        }

        tmp_rank[out_sa[0]] = 0;
        uint32_t next_classes = 1;
        for (size_t i = 1; i < n; ++i) {
            uint32_t cur = out_sa[i];
            uint32_t prev = out_sa[i - 1];
            size_t cur2 = (static_cast<size_t>(cur) + h) % n;
            size_t prev2 = (static_cast<size_t>(prev) + h) % n;
            if (rank[cur] != rank[prev] || rank[cur2] != rank[prev2]) {
                ++next_classes;
            }
            tmp_rank[cur] = next_classes - 1;
        }

        for (size_t i = 0; i < n; ++i) {
            rank[i] = tmp_rank[i];
        }
        classes = next_classes;
    }

    glorp_free(rank);
    glorp_free(tmp_sa);
    glorp_free(tmp_rank);
    glorp_free(cnt);
    return true;
}

bool encode_bwt(const uint8_t* text, size_t n, BwtEncoded* out) {
    if (!text || !out || n == 0) return false;
    out->n = n;
    out->bwt = static_cast<uint8_t*>(glorp_malloc(n));
    out->sa = static_cast<uint32_t*>(glorp_malloc(n * sizeof(uint32_t)));
    if (!out->bwt || !out->sa) {
        free_bwt(out);
        return false;
    }

    if (!build_cyclic_sa_doubling(text, n, out->sa)) {
        free_bwt(out);
        return false;
    }

    uint32_t primary = 0;
    uint32_t runs = 0;
    uint32_t max_run = 0;
    uint32_t cur_run = 0;
    uint8_t prev_ch = 0;

    for (size_t i = 0; i < n; ++i) {
        uint32_t s = out->sa[i];
        if (s == 0) {
            primary = static_cast<uint32_t>(i);
        }
        uint8_t ch = text[(static_cast<size_t>(s) + n - 1) % n];
        out->bwt[i] = ch;
        if (i == 0 || ch != prev_ch) {
            ++runs;
            if (cur_run > max_run) max_run = cur_run;
            cur_run = 1;
            prev_ch = ch;
        } else {
            ++cur_run;
        }
    }
    if (cur_run > max_run) max_run = cur_run;

    out->primary_idx = primary;
    out->run_count = runs;
    out->max_run_len = max_run;
    out->mtf_zero_runs = compute_mtf_zero_runs(out->bwt, n);
    return true;
}

void free_bwt(BwtEncoded* enc) {
    if (!enc) return;
    glorp_free(enc->bwt);
    glorp_free(enc->sa);
    enc->bwt = nullptr;
    enc->sa = nullptr;
    enc->n = 0;
}

bool build_rank_occ_table(const uint8_t* bwt, size_t n, RankOccTable* tbl) {
    if (!bwt || !tbl || n == 0) return false;
    uint32_t freq[256];
    for (size_t i = 0; i < 256; ++i) {
        freq[i] = 0;
        tbl->c_table[i] = 0;
        tbl->char_to_sym[i] = 255;
    }
    for (size_t i = 0; i < n; ++i) {
        ++freq[bwt[i]];
    }

    size_t alpha = 0;
    uint32_t total = 0;
    for (size_t ch = 0; ch < 256; ++ch) {
        tbl->c_table[ch] = total;
        if (freq[ch] > 0) {
            tbl->alphabet[alpha] = static_cast<uint8_t>(ch);
            tbl->char_to_sym[ch] = static_cast<uint8_t>(alpha);
            ++alpha;
            total += freq[ch];
        }
    }

    tbl->alpha_size = alpha;
    tbl->num_checkpoints = (n / RankOccTable::CHECKPOINT_STEP) + 1;
    tbl->occ = static_cast<uint32_t*>(glorp_calloc(tbl->num_checkpoints * alpha, sizeof(uint32_t)));
    if (!tbl->occ) return false;

    uint32_t running[256];
    for (size_t s = 0; s < alpha; ++s) running[s] = 0;

    for (size_t i = 0; i < n; ++i) {
        if ((i % RankOccTable::CHECKPOINT_STEP) == 0) {
            size_t cp = i / RankOccTable::CHECKPOINT_STEP;
            for (size_t s = 0; s < alpha; ++s) {
                tbl->occ[cp * alpha + s] = running[s];
            }
        }
        uint8_t sym = tbl->char_to_sym[bwt[i]];
        ++running[sym];
    }
    return true;
}

void free_rank_occ_table(RankOccTable* tbl) {
    if (!tbl) return;
    glorp_free(tbl->occ);
    tbl->occ = nullptr;
}

uint32_t occ_query(const RankOccTable* tbl, const uint8_t* bwt, uint8_t ch, size_t idx) {
    // Returns number of occurrences of `ch` in bwt[0 .. idx-1]
    uint8_t sym = tbl->char_to_sym[ch];
    if (sym == 255) return 0;
    size_t cp = idx / RankOccTable::CHECKPOINT_STEP;
    size_t start = cp * RankOccTable::CHECKPOINT_STEP;
    uint32_t count = tbl->occ[cp * tbl->alpha_size + sym];
    for (size_t i = start; i < idx; ++i) {
        if (bwt[i] == ch) ++count;
    }
    return count;
}

bool decode_bwt_lf(const uint8_t* bwt, size_t n, uint32_t primary_idx, uint8_t* out_text) {
    if (!bwt || !out_text || n == 0 || primary_idx >= n) return false;

    uint32_t counts[256];
    uint32_t c_start[256];
    for (size_t i = 0; i < 256; ++i) counts[i] = 0;
    for (size_t i = 0; i < n; ++i) ++counts[bwt[i]];

    uint32_t sum = 0;
    for (size_t ch = 0; ch < 256; ++ch) {
        c_start[ch] = sum;
        sum += counts[ch];
    }

    uint32_t* lf_next = static_cast<uint32_t*>(glorp_malloc(n * sizeof(uint32_t)));
    if (!lf_next) return false;

    uint32_t running[256];
    for (size_t ch = 0; ch < 256; ++ch) running[ch] = c_start[ch];

    // LF(i) = C[L[i]] + Occ(L[i], i)
    for (size_t i = 0; i < n; ++i) {
        uint8_t ch = bwt[i];
        lf_next[i] = running[ch]++;
    }

    uint32_t row = primary_idx;
    for (size_t i = n; i > 0; --i) {
        out_text[i - 1] = bwt[row];
        row = lf_next[row];
    }

    glorp_free(lf_next);
    return row == primary_idx;
}

bool verify_lf_checkpoints(const RankOccTable* tbl, const uint8_t* bwt, size_t n, uint32_t primary_idx, const uint8_t* expected) {
    if (!tbl || !bwt || !expected || n == 0) return false;
    uint32_t row = primary_idx;
    for (size_t step = 0; step < n; ++step) {
        uint8_t ch = bwt[row];
        if (expected[n - 1 - step] != ch) return false;
        uint32_t occ = occ_query(tbl, bwt, ch, row);
        row = tbl->c_table[ch] + occ;
    }
    return row == primary_idx;
}

} // namespace bwt
