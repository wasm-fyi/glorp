#include "fpc.h"
#include "datasets.h"
#include "glorp_shim.h"
#include <string.h>

typedef void (*DatasetGenFn)(double *out, size_t n_doubles);

uint64_t benchmark(void) {
    glorp_heap_reset();

    FpcState *enc = fpc_create();
    FpcState *dec = fpc_create();
    if (!enc || !dec) return 0xdead0001ULL;

    const size_t sizes[4] = { 1536, 1536, 1024, 1024 };
    const DatasetGenFn gens[4] = {
        gen_lorenz_rk4,
        gen_heat_diffusion,
        gen_kepler_orbit,
        gen_blackscholes_and_edges
    };

    const size_t max_doubles = 1536;
    const size_t max_comp_bytes = 4 + (max_doubles / 2 + 1) + max_doubles * 8;

    double *src = (double *)glorp_malloc(max_doubles * sizeof(double));
    double *dst = (double *)glorp_malloc(max_doubles * sizeof(double));
    uint8_t *comp = (uint8_t *)glorp_malloc(max_comp_bytes);
    if (!src || !dst || !comp) return 0xdead0002ULL;

    uint64_t hash = glorp_fnv1a64_init();

    /* Run each dataset independently AND also run a multi-block streaming pass */
    for (int ds = 0; ds < 4; ds++) {
        size_t n = sizes[ds];
        gens[ds](src, n);

        fpc_reset(enc);
        fpc_reset(dec);

        FpcStats stats;
        size_t clen = fpc_compress(enc, src, n, comp, max_comp_bytes, &stats);
        if (clen == 0) return 0xdead0010ULL + (uint64_t)ds;

        size_t dlen = fpc_decompress(dec, comp, clen, dst, max_doubles);
        if (dlen != n) return 0xdead0020ULL + (uint64_t)ds;

        /* Verify exact 64-bit IEEE-754 bit-pattern equality (including -0.0 and NaN payloads) */
        if (memcmp(src, dst, n * sizeof(double)) != 0) {
            return 0xdead0030ULL + (uint64_t)ds;
        }

        hash = glorp_fnv1a64_u64(hash, (uint64_t)clen);
        hash = glorp_fnv1a64_u64(hash, stats.fcm_selected);
        hash = glorp_fnv1a64_u64(hash, stats.dfcm_selected);
        hash = glorp_fnv1a64_u64(hash, stats.exact_matches);
        for (int z = 0; z < 9; z++) {
            hash = glorp_fnv1a64_u64(hash, stats.zero_byte_hist[z]);
        }
        hash = glorp_fnv1a64_bytes(hash, comp, clen);
        hash = glorp_fnv1a64_bytes(hash, dst, n * sizeof(double));
    }

    /* Odd-length streaming test across continuous predictor state (keeps tables warm!) */
    fpc_reset(enc);
    fpc_reset(dec);
    for (int ds = 0; ds < 4; ds++) {
        size_t n = sizes[ds] - 1; /* Odd count = 1535 or 1023 */
        gens[ds](src, n + 1);
        FpcStats stats;
        size_t clen = fpc_compress(enc, src, n, comp, max_comp_bytes, &stats);
        if (clen == 0) return 0xdead0040ULL + (uint64_t)ds;

        size_t dlen = fpc_decompress(dec, comp, clen, dst, max_doubles);
        if (dlen != n) return 0xdead0050ULL + (uint64_t)ds;
        if (memcmp(src, dst, n * sizeof(double)) != 0) return 0xdead0060ULL + (uint64_t)ds;

        hash = glorp_fnv1a64_u64(hash, (uint64_t)clen);
        hash = glorp_fnv1a64_bytes(hash, comp, clen);
    }

    fpc_destroy(enc);
    fpc_destroy(dec);
    glorp_free(src);
    glorp_free(dst);
    glorp_free(comp);

    return hash;
}
