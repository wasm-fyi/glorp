#include <stdint.h>
#include "glorp_shim.h"
#include "hash_util.hpp"
#include "tinylfu_sketch.hpp"
#include "slru_pool.hpp"
#include "trace_sim.hpp"

namespace {

bool verify_sketch_and_slru_invariants() {
    glorp_heap_reset();

    // 1. Verify 4-bit saturating Count-Min Sketch + Doorkeeper + SWAR halving
    wtiny::TinyLfuSketch sk;
    if (!sk.init(64)) return false;

    // First increment sets Doorkeeper only -> estimate == 1
    sk.increment(42);
    if (sk.estimate(42) != 1) return false;

    // Increment 20 more times -> saturates at 15 + 1 (doorkeeper) = 16
    for (int i = 0; i < 20; i++) sk.increment(42);
    uint32_t sat = sk.estimate(42);
    if (sat < 15 || sat > 16) return false;

    // Cold key estimate should remain <= 1
    if (sk.estimate(999999) > 1) return false;

    // 2. Verify W-TinyLFU admission competition rejects cold key against hot Protected/Probation key
    wtiny::WTinyLfuCache cache;
    if (!cache.init(20, false)) return false;

    // Prime hot keys 1..18 with high frequency
    for (uint32_t r = 0; r < 8; r++) {
        for (uint64_t k = 1; k <= 18; k++) {
            uint64_t v = 0;
            if (!cache.get(k, &v)) cache.put(k, k * 100);
        }
    }
    // Flood with cold one-hit wonders 1000..1040 -> hot keys must survive in Main!
    for (uint64_t c = 1000; c < 1040; c++) {
        cache.put(c, c);
    }
    if (!cache.verify_integrity()) return false;

    uint32_t hot_retained = 0;
    for (uint64_t k = 1; k <= 18; k++) {
        uint64_t v = 0;
        if (cache.get(k, &v)) hot_retained++;
    }
    if (hot_retained < 14) return false;
    if (cache.stats().admissions_rejected == 0) return false;

    return true;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    if (!verify_sketch_and_slru_invariants()) {
        return 0xDEAD0001ULL;
    }

    glorp_heap_reset();
    wtiny::TraceOutcome o1{};
    if (!wtiny::run_trace_simulation(512, 24000, wtiny::TracePattern::SkewedWithScans, &o1)) {
        return 0xDEAD0002ULL;
    }
    // W-TinyLFU must beat plain LRU on skewed+scan workload
    if (o1.wtiny_hits <= o1.lru_hits || o1.sketch_resets == 0) {
        return 0xDEAD0003ULL;
    }

    glorp_heap_reset();
    wtiny::TraceOutcome o2{};
    if (!wtiny::run_trace_simulation(512, 20000, wtiny::TracePattern::ShiftingHotset, &o2)) {
        return 0xDEAD0004ULL;
    }

    glorp_heap_reset();
    wtiny::TraceOutcome o3{};
    if (!wtiny::run_trace_simulation(1024, 24000, wtiny::TracePattern::ZipfBurstMix, &o3)) {
        return 0xDEAD0005ULL;
    }

    uint64_t h = 14695981039346656037ULL;
    h = wtiny::mix_checksum(h, o1.digest);
    h = wtiny::mix_checksum(h, o2.digest);
    h = wtiny::mix_checksum(h, o3.digest);
    h = wtiny::mix_checksum(h, (static_cast<uint64_t>(o1.window_resizes) << 32) | o3.sketch_resets);
    return h;
}
