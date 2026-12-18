#include "lcp.hpp"

namespace sais {

void build_kasai_lcp(
    const uint8_t* text,
    int32_t len,
    const int32_t* sa,
    int32_t* isa,
    int32_t* lcp
) {
    if (len <= 0) return;
    for (int32_t i = 0; i < len; i++) {
        isa[sa[i]] = i;
        lcp[i] = 0;
    }

    int32_t k = 0;
    for (int32_t i = 0; i < len; i++) {
        int32_t r = isa[i];
        if (r == 0) {
            k = 0;
            continue;
        }
        int32_t j = sa[r - 1];
        while (i + k < len && j + k < len && text[i + k] == text[j + k]) {
            k++;
        }
        lcp[r] = k;
        if (k > 0) k--;
    }
}

static int cmp_suffix_pat(
    const uint8_t* text,
    int32_t len,
    int32_t suffix_pos,
    const uint8_t* pat,
    int32_t pat_len
) {
    int32_t rem = len - suffix_pos;
    int32_t n = (rem < pat_len) ? rem : pat_len;
    for (int32_t i = 0; i < n; i++) {
        uint8_t a = text[suffix_pos + i];
        uint8_t b = pat[i];
        if (a < b) return -1;
        if (a > b) return 1;
    }
    if (rem < pat_len) return -1;
    return 0;
}

int32_t count_pattern(
    const uint8_t* text,
    int32_t len,
    const int32_t* sa,
    const uint8_t* pat,
    int32_t pat_len
) {
    if (len <= 0 || pat_len <= 0 || pat_len > len) return 0;

    // Lower bound: first index where suffix >= pat
    int32_t lo = 0, hi = len;
    while (lo < hi) {
        int32_t mid = lo + ((hi - lo) >> 1);
        if (cmp_suffix_pat(text, len, sa[mid], pat, pat_len) < 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    int32_t left = lo;

    // Upper bound: first index where suffix > pat (ignoring length > pat_len)
    lo = left;
    hi = len;
    while (lo < hi) {
        int32_t mid = lo + ((hi - lo) >> 1);
        if (cmp_suffix_pat(text, len, sa[mid], pat, pat_len) <= 0) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo - left;
}

uint64_t count_distinct_substrings(int32_t len, const int32_t* lcp) {
    uint64_t n = static_cast<uint64_t>(len);
    uint64_t total = (n * (n + 1)) / 2;
    uint64_t dup = 0;
    for (int32_t i = 1; i < len; i++) {
        dup += static_cast<uint64_t>(lcp[i]);
    }
    return total - dup;
}

void longest_repeated_substring(
    const int32_t* sa,
    const int32_t* lcp,
    int32_t len,
    int32_t* out_pos,
    int32_t* out_len
) {
    int32_t best_len = 0;
    int32_t best_pos = 0;
    for (int32_t i = 1; i < len; i++) {
        if (lcp[i] > best_len) {
            best_len = lcp[i];
            best_pos = sa[i];
        }
    }
    *out_pos = best_pos;
    *out_len = best_len;
}

} // namespace sais
