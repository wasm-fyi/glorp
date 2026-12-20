#include "spsc_fifo.h"
#include "glorp_shim.h"

static SpscAudioFifo g_fifo;
static float g_prod_buf[1024];
static float g_cons_buf[512];

static inline float gen_sample(uint32_t seq) {
    /* Deterministic multi-harmonic integer-indexed waveform in [-1, 1] */
    uint32_t p1 = (seq * 17u) & 255u;
    uint32_t p2 = (seq * 53u) & 255u;
    float tri1 = ((float)p1 * (1.0f / 128.0f)) - 1.0f;
    float tri2 = ((float)p2 * (1.0f / 128.0f)) - 1.0f;
    return 0.65f * tri1 + 0.35f * tri2;
}

static inline uint32_t float_bits_canon(float x) {
    if (x == 0.0f) x = 0.0f;
    union { float f; uint32_t u; } u;
    u.f = x;
    return u.u;
}

static bool run_kat(uint64_t *hash_io) {
    spsc_init(&g_fifo);

    /* 1. Fill exact capacity and verify overrun rejection */
    for (uint32_t i = 0; i < SPSC_RING_CAP; i++) {
        g_prod_buf[i] = gen_sample(i);
    }
    uint32_t w = spsc_push_block(&g_fifo, g_prod_buf, SPSC_RING_CAP);
    if (w != SPSC_RING_CAP || spsc_write_available(&g_fifo) != 0u || spsc_read_available(&g_fifo) != SPSC_RING_CAP) {
        return false;
    }
    float extra = 0.5f;
    if (spsc_push_block(&g_fifo, &extra, 1u) != 0u || g_fifo.overrun_events != 1u) {
        return false;
    }

    /* 2. Drain half, push across ring wrap, and verify unsigned 32-bit wrap-around near UINT32_MAX */
    if (spsc_discard(&g_fifo, 512u) != 512u) return false;
    if (spsc_pop_block(&g_fifo, g_cons_buf, 512u) != 512u) return false;
    for (uint32_t i = 0; i < 512u; i++) {
        if (float_bits_canon(g_cons_buf[i]) != float_bits_canon(gen_sample(512u + i))) {
            return false;
        }
    }

    /* 3. Seed head/tail just before UINT32_MAX to exercise 32-bit wrap-around arithmetic */
    spsc_init(&g_fifo);
    spsc_seed_indices(&g_fifo, 0xFFFFFF80u);
    for (uint32_t i = 0; i < 300u; i++) {
        g_prod_buf[i] = gen_sample(10000u + i);
    }
    if (spsc_push_block(&g_fifo, g_prod_buf, 300u) != 300u) return false;
    if (spsc_read_available(&g_fifo) != 300u) return false;
    if (spsc_pop_block(&g_fifo, g_cons_buf, 300u) != 300u) return false;
    for (uint32_t i = 0; i < 300u; i++) {
        if (float_bits_canon(g_cons_buf[i]) != float_bits_canon(gen_sample(10000u + i))) {
            return false;
        }
    }

    /* 4. Underrun zero-fill test */
    if (spsc_pop_block(&g_fifo, g_cons_buf, 16u) != 0u || g_fifo.underrun_events != 1u) {
        return false;
    }
    for (uint32_t i = 0; i < 16u; i++) {
        if (g_cons_buf[i] != 0.0f) return false;
    }

    *hash_io = glorp_fnv1a64_u64(*hash_io, (uint64_t)g_fifo.high_watermark);
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t hash = glorp_fnv1a64_init();

    if (!run_kat(&hash)) {
        return 0xDEADBEEFCAFE0005ULL;
    }

    /* Full decoder-to-worklet streaming simulation */
    spsc_init(&g_fifo);

    static const uint32_t prod_bursts[8] = { 192u, 320u, 128u, 448u, 96u, 384u, 256u, 160u };
    uint32_t prod_seq = 0u;
    uint32_t cons_seq = 0u;
    uint64_t total_pushed = 0u;
    uint64_t total_popped = 0u;
    uint32_t mismatches = 0u;

    const uint32_t NUM_CYCLES = 96u;
    for (uint32_t cyc = 0u; cyc < NUM_CYCLES; cyc++) {
        uint32_t burst = prod_bursts[cyc & 7u];
        uint32_t free_slots = spsc_write_available(&g_fifo);
        uint32_t attempt = burst;
        if (attempt > free_slots && (cyc % 11u) != 0u) {
            attempt = free_slots;
        }
        for (uint32_t i = 0u; i < attempt; i++) {
            g_prod_buf[i] = gen_sample(prod_seq + i);
        }
        uint32_t written = spsc_push_block(&g_fifo, g_prod_buf, attempt);
        prod_seq += written;
        total_pushed += written;

        /* AudioWorklet drains up to two 128-sample render quanta per cycle */
        uint32_t quanta = (spsc_read_available(&g_fifo) >= 256u) ? 2u : 1u;
        for (uint32_t q = 0u; q < quanta; q++) {
            uint32_t got = spsc_pop_block(&g_fifo, g_cons_buf, 128u);
            for (uint32_t i = 0u; i < got; i++) {
                uint32_t actual = float_bits_canon(g_cons_buf[i]);
                uint32_t expect = float_bits_canon(gen_sample(cons_seq + i));
                if (actual != expect) {
                    mismatches++;
                }
                hash = glorp_fnv1a64_u64(hash, (uint64_t)actual);
            }
            cons_seq += got;
            total_popped += got;
        }
        hash = glorp_fnv1a64_u64(hash, (uint64_t)spsc_read_available(&g_fifo));
    }

    /* Flush remaining samples */
    while (spsc_read_available(&g_fifo) > 0u) {
        uint32_t rem = spsc_read_available(&g_fifo);
        uint32_t chunk = rem > 128u ? 128u : rem;
        uint32_t got = spsc_pop_block(&g_fifo, g_cons_buf, chunk);
        for (uint32_t i = 0u; i < got; i++) {
            uint32_t actual = float_bits_canon(g_cons_buf[i]);
            uint32_t expect = float_bits_canon(gen_sample(cons_seq + i));
            if (actual != expect) {
                mismatches++;
            }
            hash = glorp_fnv1a64_u64(hash, (uint64_t)actual);
        }
        cons_seq += got;
        total_popped += got;
    }

    if (mismatches != 0u || total_pushed != total_popped) {
        return 0xDEADBEEFCAFE0015ULL;
    }

    hash = glorp_fnv1a64_u64(hash, total_pushed);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)g_fifo.high_watermark);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)g_fifo.overrun_events);
    hash = glorp_fnv1a64_u64(hash, (uint64_t)g_fifo.underrun_events);
    return hash;
}
