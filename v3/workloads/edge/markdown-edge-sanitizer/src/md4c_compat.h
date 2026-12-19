#ifndef MD4C_COMPAT_H
#define MD4C_COMPAT_H

#include <stddef.h>
#include <stdint.h>

static inline void *glorp_bsearch(const void *key, const void *base, size_t nmemb, size_t size,
                                  int (*compar)(const void *, const void *)) {
    const uint8_t *arr = (const uint8_t *)base;
    size_t lo = 0;
    size_t hi = nmemb;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        const void *elem = arr + mid * size;
        int cmp = compar(key, elem);
        if (cmp < 0) hi = mid;
        else if (cmp > 0) lo = mid + 1;
        else return (void *)elem;
    }
    return NULL;
}

#ifndef bsearch
#define bsearch glorp_bsearch
#endif

#endif
