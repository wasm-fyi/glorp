#include "lzend.hpp"

void build_rev_suffix_index(const uint8_t *text, uint32_t text_len, RevSuffixIndex *idx) {
    // Reversed string with unique sentinel 0 at index text_len
    uint32_t n = text_len + 1;
    idx->n = n;

    uint16_t *rev = (uint16_t *)glorp_malloc(n * sizeof(uint16_t));
    for (uint32_t i = 0; i < text_len; i++) {
        rev[i] = (uint16_t)text[text_len - 1u - i] + 1u; // shift +1 so 0 is unique sentinel
    }
    rev[text_len] = 0u;

    uint32_t *sa = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t *rk = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t *tmp = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t *sa2 = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));

    uint32_t alpha = 257u;
    uint32_t cnt_sz = (alpha > n) ? alpha : n;
    uint32_t *cnt = (uint32_t *)glorp_malloc(cnt_sz * sizeof(uint32_t));

    for (uint32_t i = 0; i < n; i++) {
        rk[i] = rev[i];
        sa[i] = i;
    }

    memset(cnt, 0, alpha * sizeof(uint32_t));
    for (uint32_t i = 0; i < n; i++) cnt[rk[i]]++;
    for (uint32_t i = 1; i < alpha; i++) cnt[i] += cnt[i - 1];
    for (uint32_t i = n; i-- > 0;) {
        uint32_t c = rk[i];
        sa[--cnt[c]] = i;
    }

    uint32_t classes = alpha;
    for (uint32_t k = 1; k < n; k <<= 1) {
        uint32_t p = 0;
        for (uint32_t i = n - k; i < n; i++) sa2[p++] = i;
        for (uint32_t i = 0; i < n; i++) {
            if (sa[i] >= k) sa2[p++] = sa[i] - k;
        }

        memset(cnt, 0, classes * sizeof(uint32_t));
        for (uint32_t i = 0; i < n; i++) cnt[rk[sa2[i]]]++;
        for (uint32_t i = 1; i < classes; i++) cnt[i] += cnt[i - 1];
        for (uint32_t i = n; i-- > 0;) {
            uint32_t v = sa2[i];
            sa[--cnt[rk[v]]] = v;
        }

        tmp[sa[0]] = 0;
        uint32_t num_cls = 1;
        for (uint32_t i = 1; i < n; i++) {
            uint32_t cur = sa[i];
            uint32_t prv = sa[i - 1];
            uint32_t cur2 = (cur + k < n) ? rk[cur + k] : 0xFFFFFFFFu;
            uint32_t prv2 = (prv + k < n) ? rk[prv + k] : 0xFFFFFFFFu;
            if (rk[cur] != rk[prv] || cur2 != prv2) num_cls++;
            tmp[cur] = num_cls - 1;
        }
        uint32_t *swap_p = rk;
        rk = tmp;
        tmp = swap_p;
        classes = num_cls;
        if (classes == n) break;
    }

    uint32_t *isa = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint8_t *bwt = (uint8_t *)glorp_malloc(n * sizeof(uint8_t));
    uint32_t counts[257];
    memset(counts, 0, sizeof(counts));

    for (uint32_t i = 0; i < n; i++) {
        uint32_t pos = sa[i];
        isa[pos] = i;
        uint16_t sym = (pos == 0) ? rev[n - 1] : rev[pos - 1];
        // Store 0 for sentinel (only at pos==1 where pos-1==0? No, sentinel is at n-1, which gives bwt=0 for pos==0).
        // Shift actual bytes back? Keep original byte in bwt when sym > 0, and track sentinel_pos separately?
        // Simpler: store (sym == 0 ? 0 : sym - 1) and sentinel is at sa_idx where prev == n-1!
        bwt[i] = (sym == 0) ? 0u : (uint8_t)(sym - 1u);
        counts[sym]++;
    }

    uint32_t acc = 0;
    for (uint32_t c = 0; c < 257; c++) {
        idx->c_tab[c] = acc;
        acc += counts[c];
    }

    // Build 64-stride rank checkpoints for shifted symbols 1..256 (mapped to 0..255)
    uint32_t num_blk = (n + 63u) / 64u + 1u;
    uint32_t *rank_blk = (uint32_t *)glorp_calloc((size_t)num_blk * 256u, sizeof(uint32_t));
    uint32_t running[256];
    memset(running, 0, sizeof(running));

    for (uint32_t i = 0; i < n; i++) {
        if ((i & 63u) == 0) {
            memcpy(&rank_blk[(i >> 6) * 256u], running, 256u * sizeof(uint32_t));
        }
        uint32_t pos = sa[i];
        uint16_t sym = (pos == 0) ? rev[n - 1] : rev[pos - 1];
        if (sym > 0) {
            running[sym - 1u]++;
        }
    }
    if ((n & 63u) == 0) {
        memcpy(&rank_blk[(n >> 6) * 256u], running, 256u * sizeof(uint32_t));
    }

    idx->sa = sa;
    idx->isa = isa;
    idx->bwt = bwt;
    idx->num_blocks = num_blk;
    idx->rank_blk = rank_blk;
}

uint32_t bwt_rev_rank(const RevSuffixIndex *idx, uint8_t c, uint32_t pos) {
    if (pos == 0) return 0;
    if (pos > idx->n) pos = idx->n;
    uint32_t blk = pos >> 6;
    uint32_t count = idx->rank_blk[blk * 256u + c];
    uint32_t start = blk << 6;
    //Note: sentinel has sa[i] == 0 so rev[n-1] == 0; only one position has sentinel!
    //Check sentinel position: if sa[j] == 0 then bwt[j] stored 0, so avoid counting sentinel as byte 0
    for (uint32_t i = start; i < pos; i++) {
        if (idx->bwt[i] == c && idx->sa[i] != 0u) {
            count++;
        }
    }
    return count;
}
