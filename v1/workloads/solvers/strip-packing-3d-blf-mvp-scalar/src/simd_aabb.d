module simd_aabb;

import core.simd;

@nogc nothrow:

/// Structure-of-Arrays storage for placed boxes in 4-wide SIMD lanes.
/// Capacity must be a multiple of 4.
enum size_t MAX_PLACED = 256;

struct PlacedSoA {
    align(16) int[MAX_PLACED] x0;
    align(16) int[MAX_PLACED] y0;
    align(16) int[MAX_PLACED] z0;
    align(16) int[MAX_PLACED] x1;
    align(16) int[MAX_PLACED] y1;
    align(16) int[MAX_PLACED] z1;
    int count;
}

pragma(inline, true)
int4 splatInt4(int v) {
    int4 r = v;
    return r;
}

pragma(inline, true)
int4 min4(int4 a, int4 b) {
    int4 r;
    foreach (k; 0 .. 4) {
        r[k] = a[k] < b[k] ? a[k] : b[k];
    }
    return r;
}

pragma(inline, true)
int4 max4(int4 a, int4 b) {
    int4 r;
    foreach (k; 0 .. 4) {
        r[k] = a[k] > b[k] ? a[k] : b[k];
    }
    return r;
}

/// Checks whether candidate box [cx0..cx1, cy0..cy1, cz0..cz1] strictly overlaps
/// any placed box in `soa`, testing 4 placed boxes simultaneously via int4 SIMD128.
bool hasOverlapSIMD(const(PlacedSoA)* soa, int cx0, int cy0, int cz0, int cx1, int cy1, int cz1) {
    const int n = soa.count;
    const int4 vcx0 = splatInt4(cx0);
    const int4 vcy0 = splatInt4(cy0);
    const int4 vcz0 = splatInt4(cz0);
    const int4 vcx1 = splatInt4(cx1);
    const int4 vcy1 = splatInt4(cy1);
    const int4 vcz1 = splatInt4(cz1);

    int i = 0;
    for (; i + 4 <= n; i += 4) {
        int4 bx0 = *cast(const(int4)*)(&soa.x0[i]);
        int4 bx1 = *cast(const(int4)*)(&soa.x1[i]);
        int4 by0 = *cast(const(int4)*)(&soa.y0[i]);
        int4 by1 = *cast(const(int4)*)(&soa.y1[i]);
        int4 bz0 = *cast(const(int4)*)(&soa.z0[i]);
        int4 bz1 = *cast(const(int4)*)(&soa.z1[i]);

        // Overlap iff (cx0 < bx1) & (bx0 < cx1) & (cy0 < by1) & (by0 < cy1) & (cz0 < bz1) & (bz0 < cz1)
        int4 ox = (vcx0 < bx1) & (bx0 < vcx1);
        int4 oy = (vcy0 < by1) & (by0 < vcy1);
        int4 oz = (vcz0 < bz1) & (bz0 < vcz1);
        int4 ov = ox & oy & oz;
        if ((ov[0] | ov[1] | ov[2] | ov[3]) != 0) {
            return true;
        }
    }
    for (; i < n; ++i) {
        if (cx0 < soa.x1[i] && soa.x0[i] < cx1 &&
            cy0 < soa.y1[i] && soa.y0[i] < cy1 &&
            cz0 < soa.z1[i] && soa.z0[i] < cz1) {
            return true;
        }
    }
    return false;
}

/// Computes total supported base area of a candidate box resting at height `cz0 > 0`
/// using 4-wide SIMD128 intersection on (x, y) rectangles whose top face equals `cz0`.
long computeSupportAreaSIMD(const(PlacedSoA)* soa, int cx0, int cy0, int cz0, int cx1, int cy1) {
    if (cz0 == 0) {
        return cast(long)(cx1 - cx0) * cast(long)(cy1 - cy0);
    }
    const int n = soa.count;
    const int4 vcx0 = splatInt4(cx0);
    const int4 vcy0 = splatInt4(cy0);
    const int4 vcz0 = splatInt4(cz0);
    const int4 vcx1 = splatInt4(cx1);
    const int4 vcy1 = splatInt4(cy1);
    const int4 zero4 = splatInt4(0);

    long support = 0;
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        int4 bz1 = *cast(const(int4)*)(&soa.z1[i]);
        int4 eqz = (bz1 == vcz0);
        if ((eqz[0] | eqz[1] | eqz[2] | eqz[3]) == 0) {
            continue;
        }
        int4 bx0 = *cast(const(int4)*)(&soa.x0[i]);
        int4 bx1 = *cast(const(int4)*)(&soa.x1[i]);
        int4 by0 = *cast(const(int4)*)(&soa.y0[i]);
        int4 by1 = *cast(const(int4)*)(&soa.y1[i]);

        int4 ix0 = max4(vcx0, bx0);
        int4 ix1 = min4(vcx1, bx1);
        int4 iy0 = max4(vcy0, by0);
        int4 iy1 = min4(vcy1, by1);

        int4 dx = max4(ix1 - ix0, zero4) & eqz;
        int4 dy = max4(iy1 - iy0, zero4) & eqz;
        foreach (k; 0 .. 4) {
            support += cast(long) dx[k] * cast(long) dy[k];
        }
    }
    for (; i < n; ++i) {
        if (soa.z1[i] == cz0) {
            int dx = (cx1 < soa.x1[i] ? cx1 : soa.x1[i]) - (cx0 > soa.x0[i] ? cx0 : soa.x0[i]);
            int dy = (cy1 < soa.y1[i] ? cy1 : soa.y1[i]) - (cy0 > soa.y0[i] ? cy0 : soa.y0[i]);
            if (dx > 0 && dy > 0) {
                support += cast(long) dx * cast(long) dy;
            }
        }
    }
    return support;
}
