#include "sais.hpp"
#include "glorp_shim.h"

namespace sais {

static inline bool get_t(const uint32_t* t_bits, int32_t i) {
    return ((t_bits[i >> 5] >> (i & 31)) & 1U) != 0;
}

static inline void set_t(uint32_t* t_bits, int32_t i, bool s_type) {
    if (s_type) {
        t_bits[i >> 5] |= (1U << (i & 31));
    } else {
        t_bits[i >> 5] &= ~(1U << (i & 31));
    }
}

static inline bool is_lms(const uint32_t* t_bits, int32_t i) {
    return i > 0 && get_t(t_bits, i) && !get_t(t_bits, i - 1);
}

static void get_buckets(const int32_t* s, int32_t n, int32_t sigma, int32_t* bkt, bool end) {
    for (int32_t i = 0; i < sigma; i++) bkt[i] = 0;
    for (int32_t i = 0; i < n; i++) bkt[s[i]]++;
    int32_t sum = 0;
    for (int32_t i = 0; i < sigma; i++) {
        sum += bkt[i];
        bkt[i] = end ? sum : (sum - bkt[i]);
    }
}

static void induce_sort(
    const int32_t* s,
    int32_t* sa,
    const uint32_t* t_bits,
    int32_t* bkt,
    int32_t n,
    int32_t sigma
) {
    // Pass 1: L-type suffixes (left to right)
    get_buckets(s, n, sigma, bkt, false);
    for (int32_t i = 0; i < n; i++) {
        int32_t j = sa[i] - 1;
        if (j >= 0 && !get_t(t_bits, j)) {
            sa[bkt[s[j]]++] = j;
        }
    }
    // Pass 2: S-type suffixes (right to left)
    get_buckets(s, n, sigma, bkt, true);
    for (int32_t i = n - 1; i >= 0; i--) {
        int32_t j = sa[i] - 1;
        if (j >= 0 && get_t(t_bits, j)) {
            sa[--bkt[s[j]]] = j;
        }
    }
}

void build_int(const int32_t* s, int32_t* sa, int32_t n, int32_t sigma) {
    if (n <= 0) return;
    if (n == 1) {
        sa[0] = 0;
        return;
    }
    if (n == 2) {
        sa[0] = 1;
        sa[1] = 0;
        return;
    }

    int32_t t_words = (n + 31) / 32;
    uint32_t* t_bits = static_cast<uint32_t*>(glorp_calloc(static_cast<size_t>(t_words), sizeof(uint32_t)));
    int32_t* bkt = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(sigma) * sizeof(int32_t)));

    // Classify S-type (1) and L-type (0)
    set_t(t_bits, n - 1, true);
    for (int32_t i = n - 2; i >= 0; i--) {
        bool st = (s[i] < s[i + 1]) || (s[i] == s[i + 1] && get_t(t_bits, i + 1));
        set_t(t_bits, i, st);
    }

    // Stage 1: Place all LMS positions at tails of S-buckets
    for (int32_t i = 0; i < n; i++) sa[i] = -1;
    get_buckets(s, n, sigma, bkt, true);
    for (int32_t i = 1; i < n; i++) {
        if (is_lms(t_bits, i)) {
            sa[--bkt[s[i]]] = i;
        }
    }

    induce_sort(s, sa, t_bits, bkt, n, sigma);

    // Compact sorted LMS substrings into sa[0..m-1]
    int32_t m = 0;
    for (int32_t i = 0; i < n; i++) {
        if (is_lms(t_bits, sa[i])) {
            sa[m++] = sa[i];
        }
    }

    // Name LMS substrings in sa[m..n-1]
    for (int32_t i = m; i < n; i++) sa[i] = -1;
    int32_t name = 0;
    int32_t prev = -1;
    for (int32_t i = 0; i < m; i++) {
        int32_t pos = sa[i];
        bool diff = false;
        if (prev < 0) {
            diff = true;
        } else {
            for (int32_t d = 0;; d++) {
                bool end_p = (d > 0) && is_lms(t_bits, prev + d);
                bool end_c = (d > 0) && is_lms(t_bits, pos + d);
                if (s[prev + d] != s[pos + d] || get_t(t_bits, prev + d) != get_t(t_bits, pos + d) || end_p != end_c) {
                    diff = true;
                    break;
                }
                if (d > 0 && (end_p || end_c)) break;
            }
        }
        if (diff) {
            name++;
            prev = pos;
        }
        sa[m + (pos >> 1)] = name - 1;
    }

    // Build reduced string s1 in the tail of sa
    int32_t j = n - 1;
    for (int32_t i = n - 1; i >= m; i--) {
        if (sa[i] >= 0) {
            sa[j--] = sa[i];
        }
    }
    int32_t* s1 = sa + n - m;
    int32_t* sa1 = sa;

    if (name < m) {
        build_int(s1, sa1, m, name);
    } else {
        for (int32_t i = 0; i < m; i++) {
            sa1[s1[i]] = i;
        }
    }

    // Map LMS indices back in original text order into s1[0..m-1]
    j = 0;
    for (int32_t i = 1; i < n; i++) {
        if (is_lms(t_bits, i)) {
            s1[j++] = i;
        }
    }
    for (int32_t i = 0; i < m; i++) {
        sa1[i] = s1[sa1[i]];
    }

    // Stage 3: Final induced sort
    for (int32_t i = m; i < n; i++) sa[i] = -1;
    get_buckets(s, n, sigma, bkt, true);
    for (int32_t i = m - 1; i >= 0; i--) {
        int32_t pos = sa[i];
        sa[i] = -1;
        sa[--bkt[s[pos]]] = pos;
    }
    induce_sort(s, sa, t_bits, bkt, n, sigma);

    glorp_free(bkt);
    glorp_free(t_bits);
}

void build_bytes(const uint8_t* text, int32_t len, int32_t* sa) {
    if (len <= 0) return;
    int32_t n = len + 1;
    int32_t* s = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));
    int32_t* full_sa = static_cast<int32_t*>(glorp_malloc(static_cast<size_t>(n) * sizeof(int32_t)));

    for (int32_t i = 0; i < len; i++) {
        s[i] = static_cast<int32_t>(text[i]) + 1;
    }
    s[len] = 0;

    build_int(s, full_sa, n, 257);

    // full_sa[0] is always the sentinel position `len`
    for (int32_t i = 0; i < len; i++) {
        sa[i] = full_sa[i + 1];
    }

    glorp_free(full_sa);
    glorp_free(s);
}

} // namespace sais
