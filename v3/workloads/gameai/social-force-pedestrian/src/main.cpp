#include "crowd.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    CrowdResult r1 = run_corridor_scenario(140, 220, 0x434F525249444F52ULL);
    CrowdResult r2 = run_bottleneck_scenario(108, 300, 0x424F54544C454E4BULL);

    uint64_t words[10] = {
        r1.evacuated_count,
        r1.jam_clamp_events,
        (uint64_t)(int64_t)(r1.lane_order_param * 10000.0f),
        (uint64_t)(int64_t)(r1.mean_speed * 10000.0f),
        r1.state_hash,
        r2.evacuated_count,
        r2.jam_clamp_events,
        (uint64_t)(int64_t)(r2.lane_order_param * 10000.0f),
        (uint64_t)(int64_t)(r2.mean_speed * 10000.0f),
        r2.state_hash,
    };
    return XXH64(words, sizeof(words), 0x48454C42494E4733ULL);
}
