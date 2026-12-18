#include "wavelet.h"
#include "glorp_shim.h"

static bool verify_kat(void) {
    enum { N = 256, SIGMA = 32 };
    uint32_t data[N];
    uint64_t rng = 0xCAFE12345678ABCDULL;
    for (uint32_t i = 0; i < N; i++) {
        data[i] = (uint32_t)(glorp_splitmix64(&rng) % SIGMA);
    }

    WaveletTree wt;
    wt_build(&wt, data, N, SIGMA);

    // 1. Check every access(i)
    for (uint32_t i = 0; i < N; i++) {
        if (wt_access(&wt, i) != data[i]) { wt_free(&wt); return false; }
    }

    // 2. Check rank & select against brute force
    for (uint32_t sym = 0; sym < SIGMA; sym++) {
        uint32_t seen = 0;
        for (uint32_t pos = 0; pos <= N; pos++) {
            if (wt_rank(&wt, sym, pos) != seen) { wt_free(&wt); return false; }
            if (pos < N && data[pos] == sym) {
                if (wt_select(&wt, sym, seen) != pos) { wt_free(&wt); return false; }
                seen++;
            }
        }
        if (wt_select(&wt, sym, seen) != N) { wt_free(&wt); return false; }
    }

    // 3. Check quantile and range_count against brute force
    uint32_t tmp[N];
    for (uint32_t q = 0; q < 64; q++) {
        uint32_t a = (uint32_t)(glorp_splitmix64(&rng) % N);
        uint32_t b = (uint32_t)(glorp_splitmix64(&rng) % N) + 1U;
        if (a > b) { uint32_t t = a; a = b; b = t; }
        if (a == b) b++;
        uint32_t len = b - a;
        for (uint32_t i = 0; i < len; i++) tmp[i] = data[a + i];
        // Insertion sort tmp
        for (uint32_t i = 1; i < len; i++) {
            uint32_t key = tmp[i];
            uint32_t j = i;
            while (j > 0 && tmp[j - 1] > key) { tmp[j] = tmp[j - 1]; j--; }
            tmp[j] = key;
        }
        uint32_t k = (uint32_t)(glorp_splitmix64(&rng) % len);
        if (wt_quantile(&wt, a, b, k) != tmp[k]) { wt_free(&wt); return false; }

        uint32_t x = (uint32_t)(glorp_splitmix64(&rng) % SIGMA);
        uint32_t y = (uint32_t)(glorp_splitmix64(&rng) % SIGMA);
        if (x > y) { uint32_t t = x; x = y; y = t; }
        uint32_t brute_rc = 0;
        for (uint32_t i = a; i < b; i++) {
            if (data[i] >= x && data[i] <= y) brute_rc++;
        }
        if (wt_range_count(&wt, a, b, x, y) != brute_rc) { wt_free(&wt); return false; }
    }

    wt_free(&wt);
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_kat()) return 0xDEAD0001ULL;

    enum { N = 16384, SIGMA = 256 };
    uint32_t *data = (uint32_t *)glorp_malloc(N * sizeof(uint32_t));
    uint64_t rng = 0x20261218A1E7E008ULL;

    // Skewed + multi-modal distribution across 256-symbol alphabet
    for (uint32_t i = 0; i < N; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t mode = (uint32_t)(r & 3ULL);
        uint32_t val;
        if (mode == 0) {
            val = (uint32_t)((r >> 4) & 15ULL); // hot low symbols
        } else if (mode == 1) {
            val = 64U + (uint32_t)(((r >> 8) * (r >> 16)) % 64ULL);
        } else {
            val = (uint32_t)((r >> 24) & 255ULL);
        }
        data[i] = val;
    }

    WaveletTree wt;
    wt_build(&wt, data, N, SIGMA);

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, wt.num_nodes);

    // 1024 access queries
    for (uint32_t q = 0; q < 1024; q++) {
        uint32_t idx = (uint32_t)(glorp_splitmix64(&rng) % N);
        acc = glorp_fnv1a64_u64(acc, wt_access(&wt, idx));
    }

    // 2048 rank + select round-trip queries
    for (uint32_t q = 0; q < 2048; q++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t sym = (uint32_t)(r % SIGMA);
        uint32_t pos = (uint32_t)((r >> 12) % (N + 1U));
        uint32_t rk = wt_rank(&wt, sym, pos);
        acc = glorp_fnv1a64_u64(acc, rk);
        if (rk > 0) {
            uint32_t sel = wt_select(&wt, sym, rk - 1U);
            acc = glorp_fnv1a64_u64(acc, sel);
        }
    }

    // 1024 range quantile + range_count queries
    for (uint32_t q = 0; q < 1024; q++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t a = (uint32_t)(r % N);
        uint32_t b = (uint32_t)((r >> 16) % N) + 1U;
        if (a > b) { uint32_t t = a; a = b; b = t; }
        if (a == b) b++;
        uint32_t k = (b - a) >> 1; // range median
        uint32_t med = wt_quantile(&wt, a, b, k);
        uint32_t x = (uint32_t)((r >> 32) & 127U);
        uint32_t y = x + (uint32_t)((r >> 40) & 127U);
        uint32_t rc = wt_range_count(&wt, a, b, x, y);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)med << 24) ^ (uint64_t)rc);
    }

    wt_free(&wt);
    glorp_free(data);
    return acc;
}
