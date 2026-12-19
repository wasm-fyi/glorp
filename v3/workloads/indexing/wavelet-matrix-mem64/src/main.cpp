#include "wavelet_matrix.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    const size_t N = 16384;
    const uint32_t BITS = 16; // alphabet [0, 65536)
    uint32_t *data = (uint32_t *)glorp_malloc(N * sizeof(uint32_t));

    uint64_t rng = 0x72A1B904C83E5F11ULL;
    for (size_t i = 0; i < N; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        if ((r & 3ULL) == 0ULL) {
            // Concentrated heavy-hitter band (Zipfian head)
            data[i] = (uint32_t)(r % 64ULL);
        } else if ((r & 3ULL) == 1ULL) {
            // Mid-band structured clusters
            data[i] = (uint32_t)(1024ULL + ((r >> 8) % 2048ULL));
        } else {
            // Full 16-bit alphabet tail
            data[i] = (uint32_t)((r >> 16) & 0xFFFFULL);
        }
    }

    WaveletMatrix64 wm;
    wm.build(data, N, BITS);

    uint64_t checksum = glorp_fnv1a64_init();

    // 1. Verify O(log sigma) access across 512 indices
    for (size_t q = 0; q < 512; q++) {
        size_t idx = (size_t)(glorp_splitmix64(&rng) % N);
        uint32_t got = wm.access(idx);
        if (got != data[idx]) return 0xDEAD0001ULL ^ idx;
        checksum = glorp_fnv1a64_u64(checksum, got);
    }

    // 2. Verify rank & select round-trip across 256 positions
    for (size_t q = 0; q < 256; q++) {
        size_t idx = (size_t)(glorp_splitmix64(&rng) % N);
        uint32_t sym = data[idx];
        size_t r_before = wm.rank(sym, idx);
        size_t pos_sel = wm.select(sym, r_before);
        if (pos_sel != idx) return 0xDEAD0002ULL ^ idx;
        checksum = glorp_fnv1a64_u64(checksum, (uint64_t)r_before);
    }

    // 3. Quantile & range_count queries (64 intervals) with spot brute-force verification
    for (uint32_t q = 0; q < 64; q++) {
        size_t a = (size_t)(glorp_splitmix64(&rng) % N);
        size_t b = (size_t)(glorp_splitmix64(&rng) % N);
        if (a > b) { size_t t = a; a = b; b = t; }
        if (b - a < 32) b = (a + 64 <= N) ? a + 64 : N;
        size_t k = (b - a) / 2;
        uint32_t med = wm.quantile(a, b, k);
        uint32_t lo_v = (uint32_t)(glorp_splitmix64(&rng) % 32768ULL);
        uint32_t hi_v = lo_v + 16384u;
        size_t rc = wm.range_count(a, b, lo_v, hi_v);

        if (q < 8) {
            size_t cnt_less = 0;
            size_t cnt_le = 0;
            size_t brute_rc = 0;
            for (size_t i = a; i < b; i++) {
                if (data[i] < med) cnt_less++;
                if (data[i] <= med) cnt_le++;
                if (data[i] >= lo_v && data[i] < hi_v) brute_rc++;
            }
            if (!(cnt_less <= k && k < cnt_le) || brute_rc != rc) {
                return 0xDEAD0003ULL ^ q;
            }
        }
        checksum = glorp_fnv1a64_u64(checksum, ((uint64_t)med << 32) | (uint64_t)rc);
    }

    // 4. Top-K frequent symbols in slices (16 queries)
    FreqItem top_buf[16];
    for (uint32_t q = 0; q < 16; q++) {
        size_t a = q * 512u;
        size_t b = a + 2048u;
        if (b > N) b = N;
        uint32_t got = wm.top_k(a, b, 8, top_buf);
        uint64_t h = XXH64(top_buf, got * sizeof(FreqItem), 0x1122334455667788ULL ^ q);
        checksum = glorp_fnv1a64_u64(checksum, h);
    }

    // 5. Dual-range intersection (16 queries)
    uint32_t inter_buf[256];
    for (uint32_t q = 0; q < 16; q++) {
        size_t l1 = (q * 317u) % (N - 1024u);
        size_t l2 = (q * 613u + 100u) % (N - 1024u);
        uint32_t cnt = wm.range_intersect(l1, l1 + 1024u, l2, l2 + 1024u, inter_buf, 256);
        uint64_t h = XXH64(inter_buf, cnt * sizeof(uint32_t), 0x9988776655443322ULL ^ q);
        checksum = glorp_fnv1a64_u64(checksum, h);
    }

    return checksum;
}
