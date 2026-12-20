#include "alt_astar.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stddef.h>
#include <stdint.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    alt::RoadGraph g;
    alt::build_road_network(g, 0x414C544C414E4431ULL);

    alt::LandmarkTable lt;
    alt::precompute_landmarks(g, lt, 1225);

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, XXH64(lt.landmarks, sizeof(lt.landmarks), 0x1234ULL));

    uint64_t rng = 0x9988776655443322ULL;
    for (int q = 0; q < 48; q++) {
        rng = glorp_splitmix64(&rng);
        int32_t sx = static_cast<int32_t>(rng % 22ULL);
        rng = glorp_splitmix64(&rng);
        int32_t sy = static_cast<int32_t>(rng % alt::kGridH);
        rng = glorp_splitmix64(&rng);
        int32_t tx = 26 + static_cast<int32_t>(rng % 24ULL);
        rng = glorp_splitmix64(&rng);
        int32_t ty = static_cast<int32_t>(rng % alt::kGridH);

        int32_t src = sy * alt::kGridW + sx;
        int32_t dst = ty * alt::kGridW + tx;
        if ((q & 1) == 1) {
            int32_t tmp = src;
            src = dst;
            dst = tmp;
        }

        alt::QueryResult res = alt::run_alt_astar(g, lt, src, dst);
        if (q < 8) {
            alt::QueryResult ref = alt::run_plain_dijkstra(g, src, dst);
            if (res.dist != ref.dist || res.dist >= alt::kInf) {
                return 0xDEAD000000000000ULL | static_cast<uint64_t>(q);
            }
        }

        uint64_t row[4] = {
            static_cast<uint64_t>(res.dist),
            static_cast<uint64_t>(res.popped),
            static_cast<uint64_t>(res.path_len),
            res.path_hash
        };
        acc = glorp_fnv1a64_u64(acc, XXH64(row, sizeof(row), static_cast<uint64_t>(q)));
    }

    return acc;
}
