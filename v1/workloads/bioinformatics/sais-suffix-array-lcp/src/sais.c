#include "sais.h"
#include "glorp_shim.h"

/* Packed bitset helpers for L/S suffix classification (0 = L-type, 1 = S-type). */
static inline int t_get(const uint8_t *t, int32_t i) {
    return (t[i >> 3] >> (i & 7)) & 1;
}

static inline void t_set(uint8_t *t, int32_t i, int v) {
    if (v) {
        t[i >> 3] |= (uint8_t)(1u << (i & 7));
    } else {
        t[i >> 3] &= (uint8_t)~(1u << (i & 7));
    }
}

static inline int is_lms(const uint8_t *t, int32_t i) {
    return i > 0 && t_get(t, i) && !t_get(t, i - 1);
}

static inline int32_t get_chr(const void *s, int32_t cs, int32_t i) {
    return cs == 1 ? (int32_t)((const uint8_t *)s)[i] : ((const int32_t *)s)[i];
}

static void get_buckets(const void *s, int32_t *bkt, int32_t n, int32_t k, int32_t cs, int end) {
    for (int32_t i = 0; i < k; i++) bkt[i] = 0;
    for (int32_t i = 0; i < n; i++) bkt[get_chr(s, cs, i)]++;
    int32_t sum = 0;
    for (int32_t i = 0; i < k; i++) {
        sum += bkt[i];
        bkt[i] = end ? sum : (sum - bkt[i]);
    }
}

static void induce_sort(const uint8_t *t, int32_t *SA, const void *s, int32_t *bkt,
                        int32_t n, int32_t k, int32_t cs) {
    /* Induce L-type suffixes left-to-right from bucket heads */
    get_buckets(s, bkt, n, k, cs, 0);
    for (int32_t i = 0; i < n; i++) {
        int32_t j = SA[i] - 1;
        if (j >= 0 && !t_get(t, j)) {
            int32_t c = get_chr(s, cs, j);
            SA[bkt[c]++] = j;
        }
    }
    /* Induce S-type suffixes right-to-left from bucket tails */
    get_buckets(s, bkt, n, k, cs, 1);
    for (int32_t i = n - 1; i >= 0; i--) {
        int32_t j = SA[i] - 1;
        if (j >= 0 && t_get(t, j)) {
            int32_t c = get_chr(s, cs, j);
            SA[--bkt[c]] = j;
        }
    }
}

static int sais_core(const void *s, int32_t *SA, int32_t n, int32_t k, int32_t cs) {
    if (n <= 0) return 0;
    if (n == 1) {
        SA[0] = 0;
        return 0;
    }

    int32_t t_bytes = (n + 7) >> 3;
    uint8_t *t = (uint8_t *)glorp_malloc((size_t)t_bytes);
    int32_t *bkt = (int32_t *)glorp_malloc((size_t)k * sizeof(int32_t));
    if (!t || !bkt) return -1;

    /* Classify each suffix as S-type (1) or L-type (0) */
    t_set(t, n - 1, 1);
    if (n >= 2) t_set(t, n - 2, 0);
    for (int32_t i = n - 2; i >= 0; i--) {
        int32_t c0 = get_chr(s, cs, i);
        int32_t c1 = get_chr(s, cs, i + 1);
        int is_s = (c0 < c1) || (c0 == c1 && t_get(t, i + 1));
        t_set(t, i, is_s);
    }

    /* Stage 1: bucket-insert LMS suffixes and induce-sort all LMS substrings */
    get_buckets(s, bkt, n, k, cs, 1);
    for (int32_t i = 0; i < n; i++) SA[i] = -1;
    for (int32_t i = 1; i < n; i++) {
        if (is_lms(t, i)) {
            int32_t c = get_chr(s, cs, i);
            SA[--bkt[c]] = i;
        }
    }
    induce_sort(t, SA, s, bkt, n, k, cs);

    /* Compact sorted LMS positions into SA[0..n1-1] */
    int32_t n1 = 0;
    for (int32_t i = 0; i < n; i++) {
        if (is_lms(t, SA[i])) {
            SA[n1++] = SA[i];
        }
    }

    /* Assign lexicographic names to LMS substrings in SA[n1..n-1] */
    for (int32_t i = n1; i < n; i++) SA[i] = -1;
    int32_t name = 0;
    int32_t prev = -1;
    for (int32_t i = 0; i < n1; i++) {
        int32_t pos = SA[i];
        int diff = 0;
        for (int32_t d = 0; d < n; d++) {
            if (prev == -1 ||
                get_chr(s, cs, pos + d) != get_chr(s, cs, prev + d) ||
                t_get(t, pos + d) != t_get(t, prev + d)) {
                diff = 1;
                break;
            }
            if (d > 0 && (is_lms(t, pos + d) || is_lms(t, prev + d))) {
                break;
            }
        }
        if (diff) {
            name++;
            prev = pos;
        }
        SA[n1 + (pos >> 1)] = name - 1;
    }

    /* Compact reduced string into s1 = SA + n - n1 */
    int32_t j = n - 1;
    for (int32_t i = n - 1; i >= n1; i--) {
        if (SA[i] >= 0) {
            SA[j--] = SA[i];
        }
    }

    /* Stage 2: solve reduced subproblem recursively if names are not unique */
    int32_t *SA1 = SA;
    int32_t *s1 = SA + n - n1;
    if (name < n1) {
        if (sais_core(s1, SA1, n1, name, (int32_t)sizeof(int32_t)) != 0) {
            glorp_free(bkt);
            glorp_free(t);
            return -1;
        }
    } else {
        for (int32_t i = 0; i < n1; i++) {
            SA1[s1[i]] = i;
        }
    }

    /* Stage 3: induce final suffix array from sorted LMS order */
    get_buckets(s, bkt, n, k, cs, 1);
    j = 0;
    for (int32_t i = 1; i < n; i++) {
        if (is_lms(t, i)) s1[j++] = i;
    }
    for (int32_t i = 0; i < n1; i++) {
        SA1[i] = s1[SA1[i]];
    }
    for (int32_t i = n1; i < n; i++) {
        SA[i] = -1;
    }
    for (int32_t i = n1 - 1; i >= 0; i--) {
        int32_t p = SA[i];
        SA[i] = -1;
        int32_t c = get_chr(s, cs, p);
        SA[--bkt[c]] = p;
    }
    induce_sort(t, SA, s, bkt, n, k, cs);

    glorp_free(bkt);
    glorp_free(t);
    return 0;
}

int sais_build_u8(const uint8_t *T, int32_t *SA, int32_t n, int32_t k) {
    return sais_core(T, SA, n, k, 1);
}
