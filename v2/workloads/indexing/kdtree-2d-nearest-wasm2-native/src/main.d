module main;

import select;
import heap;
import kdtree;

private KdTree g_tree = void;
private Point2D[NUM_POINTS] g_pts = void;
private Point2D[NUM_POINTS] g_origPts = void;

private ulong splitmix64(ref ulong state) @nogc nothrow pure {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

private double randUnit(ref ulong rng) @nogc nothrow pure {
    ulong v = splitmix64(rng) >> 11;
    return cast(double)v * (1.0 / 9007199254740992.0);
}

private ulong fnv1aU64(ulong h, ulong v) @nogc nothrow pure {
    for (int b = 0; b < 8; b++) {
        h = (h ^ ((v >> (b * 8)) & 0xFFUL)) * 1099511628211UL;
    }
    return h;
}

private ulong f64Bits(double v) @nogc nothrow pure {
    return *cast(const ulong*)&v;
}

extern(C) ulong benchmark() @nogc nothrow {
    ulong rng = 0x4B44545245453244UL;
    static immutable double[2][6] centers = [
        [150.0, 200.0], [820.0, 180.0], [490.0, 510.0],
        [210.0, 840.0], [780.0, 790.0], [500.0, 120.0]
    ];

    for (size_t i = 0; i < NUM_POINTS; i++) {
        double x, y;
        if ((i & 7) == 0) {
            /* Deliberate grid-aligned collinear points to test median-of-medians tie handling */
            x = cast(double)((i / 8) % 16) * 64.0;
            y = cast(double)(((i / 8) / 16) % 32) * 32.0;
        } else if ((i & 3) != 3) {
            size_t c = i % 6;
            double u1 = (randUnit(rng) + randUnit(rng) + randUnit(rng)) / 3.0 - 0.5;
            double u2 = (randUnit(rng) + randUnit(rng) + randUnit(rng)) / 3.0 - 0.5;
            x = centers[c][0] + u1 * 260.0;
            y = centers[c][1] + u2 * 260.0;
        } else {
            x = randUnit(rng) * 1000.0;
            y = randUnit(rng) * 1000.0;
        }
        g_origPts[i] = Point2D(x, y, cast(uint)(i + 1));
        g_pts[i] = g_origPts[i];
    }

    g_tree.build(g_pts.ptr, NUM_POINTS);

    ulong h = 14695981039346656037UL;
    h = fnv1aU64(h, cast(ulong)g_tree.nodeCount);
    for (int i = 0; i < g_tree.nodeCount; i += 17) {
        h = fnv1aU64(h, cast(ulong)g_tree.nodes[i].pt.id);
    }

    MaxHeap kdHeap;
    MaxHeap refHeap;
    static immutable size_t[3] kValues = [1, 5, 16];
    ulong totalVisited = 0;

    for (int q = 0; q < 96; q++) {
        double qx = randUnit(rng) * 1000.0;
        double qy = randUnit(rng) * 1000.0;
        size_t k = kValues[q % 3];

        uint visited = g_tree.queryKnn(qx, qy, k, kdHeap);
        totalVisited += visited;

        /* Cross-check every 3rd query with brute-force exact O(N) scan */
        if ((q % 3) == 0) {
            refHeap.reset(k);
            for (size_t i = 0; i < NUM_POINTS; i++) {
                double dx = g_origPts[i].x - qx;
                double dy = g_origPts[i].y - qy;
                refHeap.tryPush(dx * dx + dy * dy, g_origPts[i].id);
            }
            refHeap.sortAscending();
            if (kdHeap.len != refHeap.len) return 0UL;
            for (size_t j = 0; j < kdHeap.len; j++) {
                if (kdHeap.items[j].id != refHeap.items[j].id) return 0UL;
                if (f64Bits(kdHeap.items[j].dist2) != f64Bits(refHeap.items[j].dist2)) return 0UL;
            }
        }

        h = fnv1aU64(h, cast(ulong)visited);
        for (size_t j = 0; j < kdHeap.len; j++) {
            h = fnv1aU64(h, cast(ulong)kdHeap.items[j].id);
            h = fnv1aU64(h, f64Bits(kdHeap.items[j].dist2));
        }
    }

    /* Confirm branch-and-bound pruned most tree nodes */
    if (totalVisited >= cast(ulong)NUM_POINTS * 96UL / 4UL) return 0UL;
    h = fnv1aU64(h, totalVisited);

    return h;
}
