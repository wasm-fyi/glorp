module hilbert2d;

extern(C) @nogc nothrow:

private void rot2d(uint n, uint* x, uint* y, uint rx, uint ry) {
    if (ry == 0) {
        if (rx == 1) {
            *x = n - 1 - *x;
            *y = n - 1 - *y;
        }
        uint t = *x;
        *x = *y;
        *y = t;
    }
}

ulong xy2d(uint order, uint x, uint y) {
    uint n = 1u << order;
    ulong d = 0;
    for (uint s = n >> 1; s > 0; s >>= 1) {
        uint rx = (x & s) > 0 ? 1u : 0u;
        uint ry = (y & s) > 0 ? 1u : 0u;
        d += cast(ulong)(s) * cast(ulong)(s) * cast(ulong)((3u * rx) ^ ry);
        rot2d(n, &x, &y, rx, ry);
    }
    return d;
}

void d2xy(uint order, ulong d, uint* x, uint* y) {
    uint n = 1u << order;
    ulong t = d;
    *x = 0;
    *y = 0;
    for (uint s = 1; s < n; s <<= 1) {
        uint rx = 1u & cast(uint)(t / 2);
        uint ry = 1u & (cast(uint)(t) ^ rx);
        rot2d(s, x, y, rx, ry);
        *x += s * rx;
        *y += s * ry;
        t >>= 2;
    }
}

ulong morton2d(uint x, uint y) {
    ulong xx = x;
    ulong yy = y;
    xx = (xx | (xx << 16)) & 0x0000FFFF0000FFFFUL;
    xx = (xx | (xx << 8))  & 0x00FF00FF00FF00FFUL;
    xx = (xx | (xx << 4))  & 0x0F0F0F0F0F0F0F0FUL;
    xx = (xx | (xx << 2))  & 0x3333333333333333UL;
    xx = (xx | (xx << 1))  & 0x5555555555555555UL;

    yy = (yy | (yy << 16)) & 0x0000FFFF0000FFFFUL;
    yy = (yy | (yy << 8))  & 0x00FF00FF00FF00FFUL;
    yy = (yy | (yy << 4))  & 0x0F0F0F0F0F0F0F0FUL;
    yy = (yy | (yy << 2))  & 0x3333333333333333UL;
    yy = (yy | (yy << 1))  & 0x5555555555555555UL;
    return xx | (yy << 1);
}

struct HilbertRange {
    ulong lo;
    ulong hi;
}

// Recursive quadtree decomposition of a 2D AABB into contiguous Hilbert intervals
private void query_rect_rec(
    uint order,
    uint cx, uint cy, uint size,
    ulong h_base, uint orient,
    uint qx0, uint qy0, uint qx1, uint qy1,
    HilbertRange* out_ranges, uint* range_count, uint max_ranges
) {
    uint cx1 = cx + size - 1;
    uint cy1 = cy + size - 1;
    if (cx1 < qx0 || cx > qx1 || cy1 < qy0 || cy > qy1) {
        return;
    }
    ulong span = cast(ulong)(size) * cast(ulong)(size);
    if (cx >= qx0 && cx1 <= qx1 && cy >= qy0 && cy1 <= qy1) {
        ulong lo = h_base;
        ulong hi = h_base + span - 1;
        if (*range_count > 0 && out_ranges[*range_count - 1].hi + 1 == lo) {
            out_ranges[*range_count - 1].hi = hi;
        } else if (*range_count < max_ranges) {
            out_ranges[*range_count] = HilbertRange(lo, hi);
            (*range_count)++;
        }
        return;
    }
    if (size == 1) return;

    // Exact interval bounds by mapping sub-quadrant cell via xy2d when orient unused:
    // Use direct xy2d of sub-quadrant base and check containment via recursive quadtree!
    uint half = size >> 1;
    ulong qspan = cast(ulong)(half) * cast(ulong)(half);
    // Visit children in actual Hilbert curve traversal order by checking xy2d of child corners
    uint[4] sub_x = [cx, cx + half, cx, cx + half];
    uint[4] sub_y = [cy, cy, cy + half, cy + half];
    ulong[4] sub_h;
    uint[4] idx = [0, 1, 2, 3];
    for (uint k = 0; k < 4; k++) {
        ulong h = xy2d(order, sub_x[k], sub_y[k]);
        // Align to qspan boundary
        sub_h[k] = (h / qspan) * qspan;
    }
    // Sort 4 children by Hilbert interval base
    for (uint i = 0; i < 4; i++) {
        for (uint j = i + 1; j < 4; j++) {
            if (sub_h[idx[j]] < sub_h[idx[i]]) {
                uint t = idx[i];
                idx[i] = idx[j];
                idx[j] = t;
            }
        }
    }
    for (uint k = 0; k < 4; k++) {
        uint c = idx[k];
        query_rect_rec(
            order,
            sub_x[c], sub_y[c], half,
            sub_h[c], orient,
            qx0, qy0, qx1, qy1,
            out_ranges, range_count, max_ranges
        );
    }
}

uint decompose_rect_to_hilbert_ranges(
    uint order,
    uint qx0, uint qy0, uint qx1, uint qy1,
    HilbertRange* out_ranges, uint max_ranges
) {
    uint count = 0;
    uint size = 1u << order;
    query_rect_rec(order, 0, 0, size, 0, 0, qx0, qy0, qx1, qy1, out_ranges, &count, max_ranges);
    return count;
}
