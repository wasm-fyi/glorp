#include "min_snap.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static uint64_t q64(double x) {
    if (isnan(x)) return 0xDEADBEEFULL;
    return static_cast<uint64_t>(static_cast<int64_t>(floor(x * 1e5 + 0.5)));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    /* Mission A: 6-segment agile gate-slalom through tight corridors */
    static const Waypoint wps_a[7] = {
        {{0.0, 0.0, 0.5}, 0.0},
        {{1.8, 1.4, 1.3}, 0.4},
        {{3.6, -1.1, 1.9}, -0.3},
        {{5.5, 0.9, 1.1}, 0.2},
        {{7.2, -0.8, 2.0}, -0.5},
        {{8.9, 0.6, 1.4}, 0.1},
        {{10.5, 0.0, 0.8}, 0.0},
    };
    static const CorridorBox corr_a[6] = {
        {{-0.2, -0.2, 0.2}, {2.0, 1.6, 1.8}},
        {{1.6, -1.3, 1.0}, {3.8, 1.5, 2.2}},
        {{3.4, -1.3, 0.9}, {5.7, 1.1, 2.1}},
        {{5.3, -1.0, 0.9}, {7.4, 1.1, 2.2}},
        {{7.0, -1.0, 1.1}, {9.1, 0.8, 2.2}},
        {{8.7, -0.2, 0.6}, {10.7, 0.8, 1.7}},
    };
    static const double times_a[6] = {1.1, 1.3, 1.2, 1.25, 1.15, 1.1};

    TrajectoryResult ra = run_quadrotor_mission(wps_a, 7, corr_a, times_a, 4);

    /* Mission B: Vertical helix & narrow window dive */
    static const Waypoint wps_b[6] = {
        {{0.0, 0.0, 0.4}, 0.0},
        {{1.5, 1.5, 2.2}, 0.8},
        {{-1.2, 1.8, 3.1}, 1.9},
        {{-1.5, -1.4, 2.0}, 3.1},
        {{1.4, -1.2, 1.2}, 4.5},
        {{0.0, 0.0, 0.6}, 6.28},
    };
    static const CorridorBox corr_b[5] = {
        {{-0.3, -0.3, 0.2}, {1.7, 1.7, 2.5}},
        {{-1.4, 1.2, 1.9}, {1.7, 2.0, 3.3}},
        {{-1.8, -1.6, 1.8}, {-1.0, 2.0, 3.3}},
        {{-1.7, -1.6, 1.0}, {1.6, -0.9, 2.3}},
        {{-0.3, -1.4, 0.4}, {1.6, 0.3, 1.5}},
    };
    static const double times_b[5] = {1.2, 1.4, 1.3, 1.3, 1.1};

    TrajectoryResult rb = run_quadrotor_mission(wps_b, 6, corr_b, times_b, 4);

    uint64_t rec[12] = {
        q64(ra.total_snap_cost),
        q64(ra.max_thrust),
        q64(ra.max_tilt_rad),
        static_cast<uint64_t>(ra.corridor_breaches_caught),
        static_cast<uint64_t>(ra.active_set_iters),
        q64(ra.flatness_checksum),
        q64(rb.total_snap_cost),
        q64(rb.max_thrust),
        q64(rb.max_tilt_rad),
        static_cast<uint64_t>(rb.corridor_breaches_caught),
        static_cast<uint64_t>(rb.active_set_iters),
        q64(rb.flatness_checksum),
    };
    return XXH64(rec, sizeof(rec), 0x4D494E534E4150ULL);
}
