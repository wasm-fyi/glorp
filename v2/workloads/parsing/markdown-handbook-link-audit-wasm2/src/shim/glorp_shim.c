/*
 * glorp freestanding Wasm libc implementation (zero host imports, idempotent heap).
 * Compatible with Wasm 1.0 (MVP), Wasm 2.0, and Wasm 3.0 (wasm32 & wasm64).
 */
#include "glorp_shim.h"

/* -------------------------------------------------------------------------
 * Resettable Free-List + Bump Arena Allocator
 * Uses a fixed static arena (configurable via -DGLORP_HEAP_BYTES=...) so
 * repeated benchmark() invocations start from identical zero-leak state.
 * ------------------------------------------------------------------------- */
#ifndef GLORP_HEAP_BYTES
#define GLORP_HEAP_BYTES (16u * 1024u * 1024u)
#endif

typedef struct BlockHeader {
    size_t size; /* payload bytes (16-byte aligned) */
    struct BlockHeader *next_free;
    uint32_t magic;
    uint32_t is_free;
} BlockHeader;

#define BLOCK_MAGIC 0x474C5250u
#define ALIGN16(x) (((x) + 15u) & ~(size_t)15u)

static _Alignas(16) uint8_t g_heap[GLORP_HEAP_BYTES];
static size_t g_bump = 0;
static BlockHeader *g_free_list = NULL;

void glorp_heap_reset(void) {
    g_bump = 0;
    g_free_list = NULL;
}

void *glorp_malloc(size_t size) {
    if (size == 0) size = 16;
    size_t want = ALIGN16(size);

    /* First-fit search in free list */
    BlockHeader **prev = &g_free_list;
    for (BlockHeader *b = g_free_list; b != NULL; prev = &b->next_free, b = b->next_free) {
        if (b->size >= want) {
            *prev = b->next_free;
            b->next_free = NULL;
            b->is_free = 0;
            return (void *)(b + 1);
        }
    }

    size_t need = sizeof(BlockHeader) + want;
    if (g_bump + need > GLORP_HEAP_BYTES) {
        return NULL;
    }
    BlockHeader *b = (BlockHeader *)(g_heap + g_bump);
    g_bump += need;
    b->size = want;
    b->next_free = NULL;
    b->magic = BLOCK_MAGIC;
    b->is_free = 0;
    return (void *)(b + 1);
}

void glorp_free(void *ptr) {
    if (!ptr) return;
    BlockHeader *b = ((BlockHeader *)ptr) - 1;
    if (b->magic != BLOCK_MAGIC || b->is_free) return;
    b->is_free = 1;
    b->next_free = g_free_list;
    g_free_list = b;
}

void *glorp_calloc(size_t nmemb, size_t size) {
    if (nmemb == 0 || size == 0) return glorp_malloc(0);
    if (nmemb > GLORP_HEAP_BYTES || size > GLORP_HEAP_BYTES) return NULL;
    uint64_t product = (uint64_t)nmemb * size;
    if (product > GLORP_HEAP_BYTES) return NULL;
    size_t total = (size_t)product;
    void *p = glorp_malloc(total);
    if (p) {
        uint8_t *d = (uint8_t *)p;
        for (size_t i = 0; i < total; i++) d[i] = 0;
    }
    return p;
}

void *glorp_realloc(void *ptr, size_t size) {
    if (!ptr) return glorp_malloc(size);
    if (size == 0) {
        glorp_free(ptr);
        return NULL;
    }
    BlockHeader *b = ((BlockHeader *)ptr) - 1;
    if (b->size >= size) return ptr;
    void *np = glorp_malloc(size);
    if (!np) return NULL;
    uint8_t *dst = (uint8_t *)np;
    const uint8_t *src = (const uint8_t *)ptr;
    for (size_t i = 0; i < b->size; i++) dst[i] = src[i];
    glorp_free(ptr);
    return np;
}

/* Standard C allocator aliases */
void *malloc(size_t s) { return glorp_malloc(s); }
void *calloc(size_t n, size_t s) { return glorp_calloc(n, s); }
void *realloc(void *p, size_t s) { return glorp_realloc(p, s); }
void free(void *p) { glorp_free(p); }

/* -------------------------------------------------------------------------
 * Standard Memory & String Functions
 * ------------------------------------------------------------------------- */
void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        for (size_t i = 0; i < n; i++) d[i] = s[i];
    } else if (d > s) {
        for (size_t i = n; i > 0; i--) d[i - 1] = s[i - 1];
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

int memcmp(const void *a, const void *b, size_t n) {
    const uint8_t *pa = (const uint8_t *)a;
    const uint8_t *pb = (const uint8_t *)b;
    for (size_t i = 0; i < n; i++) {
        if (pa[i] != pb[i]) return (int)pa[i] - (int)pb[i];
    }
    return 0;
}

void *memchr(const void *s, int c, size_t n) {
    const uint8_t *p = (const uint8_t *)s;
    uint8_t v = (uint8_t)c;
    for (size_t i = 0; i < n; i++) {
        if (p[i] == v) return (void *)(p + i);
    }
    return NULL;
}

size_t strlen(const char *s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

size_t strnlen(const char *s, size_t maxlen) {
    size_t n = 0;
    while (n < maxlen && s[n]) n++;
    return n;
}

int strcmp(const char *a, const char *b) {
    while (*a && *a == *b) { a++; b++; }
    return (int)(unsigned char)*a - (int)(unsigned char)*b;
}

int strncmp(const char *a, const char *b, size_t n) {
    for (size_t i = 0; i < n; i++) {
        if (a[i] != b[i] || a[i] == 0) return (int)(unsigned char)a[i] - (int)(unsigned char)b[i];
    }
    return 0;
}

char *strcpy(char *dst, const char *src) {
    char *r = dst;
    while ((*dst++ = *src++) != 0) {}
    return r;
}

char *strncpy(char *dst, const char *src, size_t n) {
    size_t i = 0;
    for (; i < n && src[i]; i++) dst[i] = src[i];
    for (; i < n; i++) dst[i] = 0;
    return dst;
}

char *strchr(const char *s, int c) {
    char ch = (char)c;
    while (*s) {
        if (*s == ch) return (char *)s;
        s++;
    }
    return ch == 0 ? (char *)s : NULL;
}

char *strrchr(const char *s, int c) {
    const char *last = NULL;
    char ch = (char)c;
    while (*s) {
        if (*s == ch) last = s;
        s++;
    }
    if (ch == 0) return (char *)s;
    return (char *)last;
}

char *strstr(const char *haystack, const char *needle) {
    if (!*needle) return (char *)haystack;
    for (; *haystack; haystack++) {
        const char *h = haystack, *n = needle;
        while (*h && *n && *h == *n) { h++; n++; }
        if (!*n) return (char *)haystack;
    }
    return NULL;
}

/* Iterative heapsort qsort (deterministic, O(1) stack, no recursion overflow) */
static void swap_bytes(uint8_t *a, uint8_t *b, size_t sz) {
    for (size_t i = 0; i < sz; i++) {
        uint8_t t = a[i]; a[i] = b[i]; b[i] = t;
    }
}

void qsort(void *base, size_t nmemb, size_t size, int (*compar)(const void *, const void *)) {
    if (nmemb < 2 || size == 0) return;
    uint8_t *arr = (uint8_t *)base;
    /* Build max-heap */
    for (size_t start = nmemb / 2; start > 0; start--) {
        size_t root = start - 1;
        while (root * 2 + 1 < nmemb) {
            size_t child = root * 2 + 1;
            if (child + 1 < nmemb && compar(arr + child * size, arr + (child + 1) * size) < 0) child++;
            if (compar(arr + root * size, arr + child * size) < 0) {
                swap_bytes(arr + root * size, arr + child * size, size);
                root = child;
            } else break;
        }
    }
    for (size_t end = nmemb - 1; end > 0; end--) {
        swap_bytes(arr, arr + end * size, size);
        size_t root = 0;
        while (root * 2 + 1 < end) {
            size_t child = root * 2 + 1;
            if (child + 1 < end && compar(arr + child * size, arr + (child + 1) * size) < 0) child++;
            if (compar(arr + root * size, arr + child * size) < 0) {
                swap_bytes(arr + root * size, arr + child * size, size);
                root = child;
            } else break;
        }
    }
}

int abs(int x) { return x < 0 ? -x : x; }
long labs(long x) { return x < 0 ? -x : x; }
long long llabs(long long x) { return x < 0 ? -x : x; }

void abort(void) { __builtin_trap(); }
void __assert_fail(const char *e, const char *f, unsigned l, const char *fn) {
    (void)e; (void)f; (void)l; (void)fn;
    __builtin_trap();
}

void *bsearch(const void *key, const void *array, size_t length, size_t item_size,
              int (*compare)(const void *, const void *)) {
    const unsigned char *base = array;
    size_t low = 0;
    while (low < length) {
        size_t middle = low + (length - low) / 2;
        const unsigned char *item = base + middle * item_size;
        int order = compare(key, item);
        if (order == 0) return (void *)item;
        if (order < 0) length = middle;
        else low = middle + 1;
    }
    return NULL;
}

#include <stdio.h>

static FILE fatal_stream;
FILE *stderr = &fatal_stream;

size_t fread(void *buffer, size_t size, size_t count, FILE *stream) {
    (void)buffer;
    (void)size;
    (void)count;
    (void)stream;
    __builtin_trap();
}

int fprintf(FILE *stream, const char *format, ...) {
    (void)stream;
    (void)format;
    // cmark sends fatal allocator diagnostics to this stream.
    __builtin_trap();
}
