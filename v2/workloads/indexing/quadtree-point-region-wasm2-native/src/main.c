#include "quadtree.h"
#include "glorp_shim.h"

#define NUM_POINTS 2048

static inline double rand_unit(uint64_t *rng) {
    uint64_t v = glorp_splitmix64(rng) >> 11; /* 53 bits */
    return (double)v * (1.0 / 9007199254740992.0);
}

static uint64_t verify_queries(const Quadtree *qt, const QtPoint *pts, int32_t npts, uint64_t h) {
    uint32_t out_ids[NUM_POINTS];
    uint64_t rng = 0x5155414454524545ULL;

    /* 64 AABB range queries */
    for (int q = 0; q < 64; q++) {
        double cx = rand_unit(&rng) * 1024.0;
        double cy = rand_unit(&rng) * 1024.0;
        double hw = 20.0 + rand_unit(&rng) * 140.0;
        double hh = 20.0 + rand_unit(&rng) * 140.0;
        double xmin = cx - hw, xmax = cx + hw;
        double ymin = cy - hh, ymax = cy + hh;

        uint32_t visited = 0;
        int32_t got = qt_query_aabb(qt, xmin, ymin, xmax, ymax, out_ids, NUM_POINTS, &visited);

        uint32_t got_xor = 0;
        for (int32_t i = 0; i < got; i++) got_xor ^= out_ids[i] * 2654435761u;

        int32_t ref_cnt = 0;
        uint32_t ref_xor = 0;
        for (int32_t i = 0; i < npts; i++) {
            if (!pts[i].active) continue;
            if (pts[i].x >= xmin && pts[i].x <= xmax && pts[i].y >= ymin && pts[i].y <= ymax) {
                ref_cnt++;
                ref_xor ^= pts[i].id * 2654435761u;
            }
        }
        if (got != ref_cnt || got_xor != ref_xor) return 0;

        h = glorp_fnv1a64_u64(h, (uint64_t)got);
        h = glorp_fnv1a64_u64(h, (uint64_t)got_xor);
        h = glorp_fnv1a64_u64(h, (uint64_t)visited);
    }

    /* 64 circular range queries */
    for (int q = 0; q < 64; q++) {
        double qx = rand_unit(&rng) * 1024.0;
        double qy = rand_unit(&rng) * 1024.0;
        double radius = 15.0 + rand_unit(&rng) * 160.0;
        double r2 = radius * radius;

        uint32_t visited = 0;
        int32_t got = qt_query_circle(qt, qx, qy, radius, out_ids, NUM_POINTS, &visited);

        uint32_t got_xor = 0;
        for (int32_t i = 0; i < got; i++) got_xor ^= out_ids[i] * 2654435761u;

        int32_t ref_cnt = 0;
        uint32_t ref_xor = 0;
        for (int32_t i = 0; i < npts; i++) {
            if (!pts[i].active) continue;
            double dx = pts[i].x - qx;
            double dy = pts[i].y - qy;
            if (dx * dx + dy * dy <= r2) {
                ref_cnt++;
                ref_xor ^= pts[i].id * 2654435761u;
            }
        }
        if (got != ref_cnt || got_xor != ref_xor) return 0;

        h = glorp_fnv1a64_u64(h, (uint64_t)got);
        h = glorp_fnv1a64_u64(h, (uint64_t)got_xor);
        h = glorp_fnv1a64_u64(h, (uint64_t)visited);
    }

    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    QtPoint *pts = (QtPoint *)glorp_malloc(NUM_POINTS * sizeof(QtPoint));
    if (!pts) return 0;

    Quadtree qt;
    qt_init(&qt, 512.0, 512.0, 512.0, 256);

    uint64_t rng = 0x123456789ABCDEF0ULL;
    const double centers[4][2] = {
        {220.0, 260.0}, {780.0, 240.0}, {310.0, 790.0}, {740.0, 760.0}
    };

    for (int32_t i = 0; i < NUM_POINTS; i++) {
        double x, y;
        if ((i & 3) != 3) {
            int c = i & 3;
            double u1 = (rand_unit(&rng) + rand_unit(&rng) + rand_unit(&rng)) / 3.0 - 0.5;
            double u2 = (rand_unit(&rng) + rand_unit(&rng) + rand_unit(&rng)) / 3.0 - 0.5;
            x = centers[c][0] + u1 * 320.0;
            y = centers[c][1] + u2 * 320.0;
        } else {
            x = rand_unit(&rng) * 1020.0 + 2.0;
            y = rand_unit(&rng) * 1020.0 + 2.0;
        }
        if (x < 0.0) x = 0.0;
        if (x > 1024.0) x = 1024.0;
        if (y < 0.0) y = 0.0;
        if (y > 1024.0) y = 1024.0;

        pts[i].x = x;
        pts[i].y = y;
        pts[i].id = (uint32_t)(i + 1);
        pts[i].active = 1;
        if (!qt_insert(&qt, pts[i])) return 0;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)qt.node_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)qt.splits);
    h = glorp_fnv1a64_u64(h, (uint64_t)qt.total_points);

    h = verify_queries(&qt, pts, NUM_POINTS, h);
    if (h == 0) return 0;

    /* Remove 256 points (exercising leaf collapse) and re-verify */
    for (int32_t i = 0; i < NUM_POINTS; i += 8) {
        if (!qt_remove(&qt, pts[i].id, pts[i].x, pts[i].y)) return 0;
        pts[i].active = 0;
    }
    h = glorp_fnv1a64_u64(h, (uint64_t)qt.total_points);
    h = verify_queries(&qt, pts, NUM_POINTS, h);

    return h;
}
