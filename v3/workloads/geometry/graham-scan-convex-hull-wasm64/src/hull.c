#include "hull.h"

static inline int64_t cross2(Point2i a, Point2i b, Point2i c) {
    return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

static inline uint64_t dist2(Point2i a, Point2i b) {
    int64_t dx = b.x - a.x;
    int64_t dy = b.y - a.y;
    return (uint64_t)(dx * dx + dy * dy);
}

static inline int polar_less(Point2i anchor, Point2i a, Point2i b) {
    int64_t cr = cross2(anchor, a, b);
    if (cr != 0) return cr > 0;
    return dist2(anchor, a) < dist2(anchor, b);
}

static void insertion_sort_polar(Point2i anchor, Point2i *arr, uint32_t lo, uint32_t hi) {
    for (uint32_t i = lo + 1; i <= hi; ++i) {
        Point2i key = arr[i];
        uint32_t j = i;
        while (j > lo && polar_less(anchor, key, arr[j - 1])) {
            arr[j] = arr[j - 1];
            j--;
        }
        arr[j] = key;
    }
}

static void sort_polar(Point2i anchor, Point2i *arr, uint32_t lo, uint32_t hi) {
    while (hi > lo) {
        if (hi - lo <= 16) {
            insertion_sort_polar(anchor, arr, lo, hi);
            return;
        }
        uint32_t mid = lo + ((hi - lo) >> 1);
        if (polar_less(anchor, arr[mid], arr[lo])) {
            Point2i t = arr[mid]; arr[mid] = arr[lo]; arr[lo] = t;
        }
        if (polar_less(anchor, arr[hi], arr[lo])) {
            Point2i t = arr[hi]; arr[hi] = arr[lo]; arr[lo] = t;
        }
        if (polar_less(anchor, arr[hi], arr[mid])) {
            Point2i t = arr[hi]; arr[hi] = arr[mid]; arr[mid] = t;
        }
        Point2i pivot = arr[mid];
        uint32_t i = lo;
        uint32_t j = hi;
        for (;;) {
            while (polar_less(anchor, arr[i], pivot)) i++;
            while (polar_less(anchor, pivot, arr[j])) j--;
            if (i >= j) break;
            Point2i t = arr[i]; arr[i] = arr[j]; arr[j] = t;
            i++;
            j--;
        }
        if (j - lo < hi - j) {
            if (lo < j) sort_polar(anchor, arr, lo, j);
            lo = j + 1;
        } else {
            if (j + 1 < hi) sort_polar(anchor, arr, j + 1, hi);
            hi = j;
        }
    }
}

uint32_t graham_scan_hull(Point2i *pts, uint32_t n, Point2i *out_hull, HullSummary *summary) {
    summary->hull_len = 0;
    summary->pruned_count = 0;
    summary->verified_inside = 0;
    summary->violations = 0;
    summary->double_area = 0;

    if (n == 0) return 0;

    // 1. Locate lowest-y (tie-break: leftmost-x) anchor and swap into slot 0
    uint32_t anchor_idx = 0;
    for (uint32_t i = 1; i < n; ++i) {
        if (pts[i].y < pts[anchor_idx].y ||
            (pts[i].y == pts[anchor_idx].y && pts[i].x < pts[anchor_idx].x)) {
            anchor_idx = i;
        }
    }
    Point2i tmp = pts[0];
    pts[0] = pts[anchor_idx];
    pts[anchor_idx] = tmp;
    Point2i anchor = pts[0];

    // 2. Polar-angle sort remaining points around anchor
    if (n > 2) {
        sort_polar(anchor, pts, 1, n - 1);
    }

    // Remove duplicate points equal to anchor or keep only farthest collinear point per ray
    uint32_t m = 1;
    for (uint32_t i = 1; i < n; ++i) {
        if (pts[i].x == anchor.x && pts[i].y == anchor.y) {
            summary->pruned_count++;
            continue;
        }
        while (i + 1 < n && cross2(anchor, pts[i], pts[i + 1]) == 0) {
            summary->pruned_count++;
            i++;
        }
        pts[m++] = pts[i];
    }

    // 3. Monotonic stack scan pruning clockwise / collinear turns
    uint32_t k = 0;
    for (uint32_t i = 0; i < m; ++i) {
        while (k >= 2 && cross2(out_hull[k - 2], out_hull[k - 1], pts[i]) <= 0) {
            k--;
            summary->pruned_count++;
        }
        out_hull[k++] = pts[i];
    }

    // 4. Verify strict convexity & compute 2*Area via shoelace formula
    if (k >= 3) {
        int64_t area2 = 0;
        for (uint32_t i = 0; i < k; ++i) {
            Point2i a = out_hull[i];
            Point2i b = out_hull[(i + 1) % k];
            Point2i c = out_hull[(i + 2) % k];
            if (cross2(a, b, c) <= 0) {
                summary->violations++;
            }
            area2 += a.x * b.y - a.y * b.x;
        }
        summary->double_area = (uint64_t)(area2 < 0 ? -area2 : area2);

        // Verify all input vertices lie on or to the left of every hull edge
        for (uint32_t p = 0; p < n; ++p) {
            int ok = 1;
            for (uint32_t i = 0; i < k; ++i) {
                if (cross2(out_hull[i], out_hull[(i + 1) % k], pts[p]) < 0) {
                    ok = 0;
                    break;
                }
            }
            if (ok) summary->verified_inside++;
            else summary->violations++;
        }
    }

    summary->hull_len = k;
    return k;
}
