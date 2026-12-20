#include "glorp_shim.h"
#include "xxhash.h"
#include "hull.h"

#include <stdint.h>

static void gen_cloud(uint32_t kind, uint32_t n, Point2i *pts, uint64_t *rng) {
    for (uint32_t i = 0; i < n; ++i) {
        uint64_t r1 = glorp_splitmix64(rng);
        uint64_t r2 = glorp_splitmix64(rng);
        int64_t x = 0, y = 0;
        switch (kind) {
            case 0: {
                // Uniform bounded box scatter
                x = (int64_t)(r1 % 20001ULL) - 10000;
                y = (int64_t)(r2 % 20001ULL) - 10000;
                break;
            }
            case 1: {
                // Dense interior + parabolic rim points
                if ((i & 3u) == 0u) {
                    int64_t t = (int64_t)(i) - (int64_t)(n / 2);
                    x = t * 19;
                    y = (t * t) / 16 - 4000;
                } else {
                    x = (int64_t)(r1 % 12001ULL) - 6000;
                    y = (int64_t)(r2 % 8001ULL) - 3500;
                }
                break;
            }
            case 2: {
                // Integer grid lattice with lots of collinear boundary edges
                x = (int64_t)(r1 % 41ULL) * 250 - 5000;
                y = (int64_t)(r2 % 41ULL) * 250 - 5000;
                break;
            }
            case 3: {
                // Diamond / octagonal star clusters
                int64_t arm = (int64_t)(i % 8u);
                int64_t rad = (int64_t)(r1 % 9000ULL) + 500;
                int64_t dx[8] = { 1, 1, 0, -1, -1, -1, 0, 1 };
                int64_t dy[8] = { 0, 1, 1, 1, 0, -1, -1, -1 };
                x = dx[arm] * rad + (int64_t)(r2 % 601ULL) - 300;
                y = dy[arm] * rad + (int64_t)((r2 >> 16) % 601ULL) - 300;
                break;
            }
            default: {
                // Narrow diagonal sliver with collinear duplicates
                int64_t t = (int64_t)(r1 % 16001ULL) - 8000;
                x = t;
                y = t / 3 + (int64_t)(r2 % 401ULL) - 200;
                break;
            }
        }
        pts[i].x = x;
        pts[i].y = y;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    XXH64_state_t *state = XXH64_createState();
    XXH64_reset(state, 0x47524148414D3244ULL);

    const uint32_t counts[5] = { 512, 640, 480, 720, 400 };
    uint64_t rng = 0x13579BDF2468ACE0ULL;

    for (uint32_t c = 0; c < 5; ++c) {
        uint32_t n = counts[c];
        Point2i *pts = (Point2i *)glorp_malloc(n * sizeof(Point2i));
        Point2i *hull = (Point2i *)glorp_malloc(n * sizeof(Point2i));
        gen_cloud(c, n, pts, &rng);

        HullSummary summary;
        uint32_t k = graham_scan_hull(pts, n, hull, &summary);

        XXH64_update(state, &summary, sizeof(summary));
        XXH64_update(state, hull, k * sizeof(Point2i));

        glorp_free(hull);
        glorp_free(pts);
    }

    uint64_t digest = XXH64_digest(state);
    XXH64_freeState(state);
    return digest;
}
