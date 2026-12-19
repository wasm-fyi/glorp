#include "lzend.hpp"

// Iterative Max-Segment Tree storing (phrase_id + 1) in SA(T^rev) order
struct MaxSegTree {
    uint32_t size;
    int32_t *tree;

    void init(uint32_t n) {
        uint32_t p = 1;
        while (p < n) p <<= 1;
        size = p;
        tree = (int32_t *)glorp_malloc((size_t)(2u * p) * sizeof(int32_t));
        for (uint32_t i = 0; i < 2u * p; i++) tree[i] = -1;
    }

    void update(uint32_t idx, int32_t phrase_id) {
        uint32_t pos = size + idx;
        tree[pos] = phrase_id;
        for (pos >>= 1; pos >= 1; pos >>= 1) {
            int32_t a = tree[pos << 1];
            int32_t b = tree[(pos << 1) | 1u];
            tree[pos] = (a > b) ? a : b;
        }
    }

    int32_t query_max(uint32_t l, uint32_t r) const {
        int32_t res = -1;
        uint32_t left = l + size;
        uint32_t right = r + size;
        while (left < right) {
            if (left & 1u) {
                if (tree[left] > res) res = tree[left];
                left++;
            }
            if (right & 1u) {
                right--;
                if (tree[right] > res) res = tree[right];
            }
            left >>= 1;
            right >>= 1;
        }
        return res;
    }
};

uint32_t lzend_compress(const uint8_t *text, uint32_t text_len, const RevSuffixIndex *idx) {
    pm_reset(text_len * 16u + 64u);

    MaxSegTree seg;
    seg.init(idx->n);

    uint32_t *end_positions = (uint32_t *)glorp_malloc(text_len * sizeof(uint32_t));
    uint32_t num_phrases = 0;
    uint32_t pos = 0;

    while (pos < text_len) {
        uint32_t best_len = 0;
        uint32_t best_src = 0xFFFFFFFFu;

        uint32_t lo = 0;
        uint32_t hi = idx->n;
        // Try extending factor length k = 1, 2, ... up to remaining text_len - pos - 1
        for (uint32_t k = 0; pos + k + 1u < text_len; k++) {
            uint8_t ch = text[pos + k];
            uint32_t c_base = idx->c_tab[(uint32_t)ch + 1u];
            lo = c_base + bwt_rev_rank(idx, ch, lo);
            hi = c_base + bwt_rev_rank(idx, ch, hi);
            if (lo >= hi) break;

            int32_t cand_phrase = seg.query_max(lo, hi);
            if (cand_phrase < 0) break;

            uint32_t cand_end = end_positions[(uint32_t)cand_phrase];
            if (cand_end >= k) {
                best_len = k + 1u;
                best_src = (uint32_t)cand_phrase;
            }
        }

        uint32_t end_pos = pos + best_len;
        uint8_t next_ch = text[end_pos];
        pm_write_phrase(num_phrases, best_src, best_len, end_pos, (uint32_t)next_ch);
        end_positions[num_phrases] = end_pos;

        // Mark end_pos in SA(T^rev) order (reversed index = text_len - 1 - end_pos)
        uint32_t rev_idx = text_len - 1u - end_pos;
        uint32_t sa_slot = idx->isa[rev_idx];
        seg.update(sa_slot, (int32_t)num_phrases);

        num_phrases++;
        pos = end_pos + 1u;
    }

    return num_phrases;
}

void lzend_decompress_all(uint32_t num_phrases, uint8_t *out, uint32_t out_len) {
    uint32_t pos = 0;
    for (uint32_t p = 0; p < num_phrases; p++) {
        LzEndPhrase ph;
        pm_read_phrase(p, &ph);
        if (ph.len > 0) {
            LzEndPhrase src_ph;
            pm_read_phrase(ph.src_phrase, &src_ph);
            uint32_t src_start = src_ph.end_pos + 1u - ph.len;
            for (uint32_t k = 0; k < ph.len; k++) {
                out[pos + k] = out[src_start + k];
            }
            pos += ph.len;
        }
        if (pos < out_len) {
            out[pos++] = (uint8_t)ph.next_char;
        }
    }
}

static uint8_t extract_single(uint32_t num_phrases, uint32_t pos) {
    // Iterative factor-end-aligned walk inside isolated $phrase_mem
    while (true) {
        uint32_t p = pm_find_phrase_for_pos(num_phrases, pos);
        LzEndPhrase ph;
        pm_read_phrase(p, &ph);
        if (pos == ph.end_pos) {
            return (uint8_t)ph.next_char;
        }
        // Offset from end_pos (1 .. ph.len)
        uint32_t back = ph.end_pos - pos;
        LzEndPhrase src_ph;
        pm_read_phrase(ph.src_phrase, &src_ph);
        pos = src_ph.end_pos + 1u - back;
    }
}

void lzend_extract_substr(uint32_t num_phrases, uint32_t start, uint32_t len, uint8_t *out) {
    // Extract right-to-left using factor-end alignment inside $phrase_mem
    for (uint32_t i = 0; i < len; i++) {
        out[i] = extract_single(num_phrases, start + i);
    }
}
