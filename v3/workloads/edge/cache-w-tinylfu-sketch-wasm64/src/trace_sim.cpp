#include "trace_sim.hpp"
#include "slru_pool.hpp"
#include "hash_util.hpp"

namespace wtiny {

static inline uint64_t lcg64(uint64_t& state) {
    state = state * 6364136223846793005ULL + 1442695040888963407ULL;
    return state;
}

static uint64_t sample_key(uint32_t step, uint32_t num_ops, TracePattern pat, uint64_t& rng) {
    uint64_t r = lcg64(rng);
    if (pat == TracePattern::SkewedWithScans) {
        // Periodic sequential scan pollution bursts amidst skewed hot working set
        if ((step & 2047u) >= 1300u && (step & 2047u) < 1750u) {
            return 0x100000ULL + static_cast<uint64_t>(step);
        }
        uint64_t pct = (r >> 32) % 100ULL;
        if (pct < 65ULL) return 1ULL + ((r >> 40) % 180ULL);
        if (pct < 90ULL) return 200ULL + ((r >> 40) % 700ULL);
        return 1000ULL + ((r >> 40) % 6000ULL);
    } else if (pat == TracePattern::ShiftingHotset) {
        // Working set shifts every quarter of the trace to exercise CM-Sketch halving
        uint32_t epoch = (step * 4u) / num_ops;
        uint64_t base = static_cast<uint64_t>(epoch) * 600ULL;
        uint64_t pct = (r >> 32) % 100ULL;
        if (pct < 75ULL) return base + 1ULL + ((r >> 40) % 240ULL);
        return base + 300ULL + ((r >> 40) % 2500ULL);
    } else {
        // Power-law-like piecewise hot/warm/cold + occasional recency spikes
        uint64_t u = (r >> 32) % 1000ULL;
        if (u < 450ULL) return 1ULL + ((r >> 44) % 96ULL);
        if (u < 750ULL) return 100ULL + ((r >> 44) % 384ULL);
        if (u < 920ULL) return 500ULL + ((r >> 44) % 1500ULL);
        return 5000ULL + ((r >> 40) % 12000ULL);
    }
}

bool run_trace_simulation(uint32_t capacity, uint32_t num_ops, TracePattern pattern, TraceOutcome* out) {
    WTinyLfuCache cache;
    BaselineLruCache lru;
    if (!cache.init(capacity, true)) return false;
    if (!lru.init(capacity)) return false;

    uint64_t rng = 0x9E3779B97F4A7C15ULL ^ (static_cast<uint64_t>(pattern) * 0xBF58476D1CE4E5B9ULL);
    uint64_t h = 14695981039346656037ULL;

    for (uint32_t step = 0; step < num_ops; step++) {
        uint64_t key = sample_key(step, num_ops, pattern, rng);
        uint64_t val = 0;
        if (cache.get(key, &val)) {
            h = mix_checksum(h, val);
        } else {
            uint64_t new_val = hash_key64(key ^ step, 0xA0761D6478BD642FULL);
            cache.put(key, new_val);
            h = mix_checksum(h, new_val);
        }
        lru.access_or_insert(key, key ^ step);
    }

    if (!cache.verify_integrity()) return false;

    const CacheStats& st = cache.stats();
    out->wtiny_hits = st.hits;
    out->wtiny_misses = st.misses;
    out->lru_hits = lru.hits();
    out->admissions_won = st.admissions_won;
    out->admissions_rejected = st.admissions_rejected;
    out->sketch_resets = cache.sketch().reset_count();
    out->window_resizes = st.window_resizes;

    h = mix_checksum(h, cache.digest_state());
    h = mix_checksum(h, (static_cast<uint64_t>(st.hits) << 32) | st.misses);
    h = mix_checksum(h, (static_cast<uint64_t>(st.admissions_won) << 32) | st.admissions_rejected);
    h = mix_checksum(h, (static_cast<uint64_t>(cache.sketch().reset_count()) << 32) | lru.hits());
    out->digest = h;
    return true;
}

} // namespace wtiny
