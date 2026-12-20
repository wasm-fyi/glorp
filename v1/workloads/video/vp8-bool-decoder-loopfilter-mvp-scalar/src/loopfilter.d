module loopfilter;

import core.simd;
import ldc.simd;

@nogc nothrow:

pragma(inline, true)
private int absInt(int x) { return x < 0 ? -x : x; }

pragma(inline, true)
private int clampSigned(int x, int lo, int hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

pragma(inline, true)
private ubyte clampU8(int x) {
    return cast(ubyte)(x < 0 ? 0 : (x > 255 ? 255 : x));
}

// RFC 6386 Section 15.2 VP8 Normal Loop Filter Kernel on a single edge tap
private void filterTap(ubyte* s, int step, int flimit, int blimit, int hev_thresh) {
    int p3 = cast(int)s[-4 * step];
    int p2 = cast(int)s[-3 * step];
    int p1 = cast(int)s[-2 * step];
    int p0 = cast(int)s[-1 * step];
    int q0 = cast(int)s[ 0 * step];
    int q1 = cast(int)s[ 1 * step];
    int q2 = cast(int)s[ 2 * step];
    int q3 = cast(int)s[ 3 * step];

    // Mask check
    if (absInt(p0 - q0) * 2 + (absInt(p1 - q1) >> 1) > blimit) return;
    if (absInt(p3 - p2) > flimit || absInt(p2 - p1) > flimit || absInt(p1 - p0) > flimit ||
        absInt(q3 - q2) > flimit || absInt(q2 - q1) > flimit || absInt(q1 - q0) > flimit) {
        return;
    }

    bool hev = (absInt(p1 - p0) > hev_thresh) || (absInt(q1 - q0) > hev_thresh);
    int w = clampSigned(p1 - q1, -128, 127);
    if (hev) {
        int a = clampSigned(w + 3 * (q0 - p0), -128, 127);
        int f1 = clampSigned((a + 4) >> 3, -128, 127);
        int f2 = clampSigned((a + 3) >> 3, -128, 127);
        s[-1 * step] = clampU8(p0 + f2);
        s[ 0 * step] = clampU8(q0 - f1);
    } else {
        int a = clampSigned(3 * (q0 - p0), -128, 127);
        int f1 = clampSigned((a + 4) >> 3, -128, 127);
        int f2 = clampSigned((a + 3) >> 3, -128, 127);
        s[-1 * step] = clampU8(p0 + f2);
        s[ 0 * step] = clampU8(q0 - f1);
        int a1 = (f1 + 1) >> 1;
        s[-2 * step] = clampU8(p1 + a1);
        s[ 1 * step] = clampU8(q1 - a1);
    }
}

private void filterMbEdgeTap(ubyte* s, int step, int flimit, int blimit, int hev_thresh) {
    int p3 = cast(int)s[-4 * step];
    int p2 = cast(int)s[-3 * step];
    int p1 = cast(int)s[-2 * step];
    int p0 = cast(int)s[-1 * step];
    int q0 = cast(int)s[ 0 * step];
    int q1 = cast(int)s[ 1 * step];
    int q2 = cast(int)s[ 2 * step];
    int q3 = cast(int)s[ 3 * step];

    if (absInt(p0 - q0) * 2 + (absInt(p1 - q1) >> 1) > blimit) return;
    if (absInt(p3 - p2) > flimit || absInt(p2 - p1) > flimit || absInt(p1 - p0) > flimit ||
        absInt(q3 - q2) > flimit || absInt(q2 - q1) > flimit || absInt(q1 - q0) > flimit) {
        return;
    }

    bool hev = (absInt(p1 - p0) > hev_thresh) || (absInt(q1 - q0) > hev_thresh);
    if (hev) {
        int a = clampSigned(clampSigned(p1 - q1, -128, 127) + 3 * (q0 - p0), -128, 127);
        int f1 = clampSigned((a + 4) >> 3, -128, 127);
        int f2 = clampSigned((a + 3) >> 3, -128, 127);
        s[-1 * step] = clampU8(p0 + f2);
        s[ 0 * step] = clampU8(q0 - f1);
    } else {
        int w = clampSigned(clampSigned(p1 - q1, -128, 127) + 3 * (q0 - p0), -128, 127);
        int a = (27 * w + 63) >> 7;
        s[-1 * step] = clampU8(p0 + a);
        s[ 0 * step] = clampU8(q0 - a);
        a = (18 * w + 63) >> 7;
        s[-2 * step] = clampU8(p1 + a);
        s[ 1 * step] = clampU8(q1 - a);
        a = (9 * w + 63) >> 7;
        s[-3 * step] = clampU8(p2 + a);
        s[ 2 * step] = clampU8(q2 - a);
    }
}

void vp8LoopFilterFrame(ubyte* y_plane, ubyte* u_plane, ubyte* v_plane,
                        int width, int height, int filter_level, int sharpness) {
    if (filter_level <= 0) return;

    int mb_cols = width >> 4;
    int mb_rows = height >> 4;
    int uv_w = width >> 1;

    int interior_limit = filter_level;
    if (sharpness > 0) {
        interior_limit >>= (sharpness > 4 ? 2 : 1);
        int cap = 9 - sharpness;
        if (interior_limit > cap) interior_limit = cap;
    }
    if (interior_limit < 1) interior_limit = 1;

    int hev_thresh = (filter_level >= 40) ? 2 : ((filter_level >= 15) ? 1 : 0);
    int mb_blimit = (filter_level + 2) * 2 + interior_limit;
    int sb_blimit = filter_level * 2 + interior_limit;

    for (int mby = 0; mby < mb_rows; mby++) {
        for (int mbx = 0; mbx < mb_cols; mbx++) {
            ubyte* y_mb = y_plane + (mby * 16) * width + mbx * 16;
            ubyte* u_mb = u_plane + (mby * 8) * uv_w + mbx * 8;
            ubyte* v_mb = v_plane + (mby * 8) * uv_w + mbx * 8;

            // Vertical MB edge (left edge)
            if (mbx > 0) {
                for (int r = 0; r < 16; r++) {
                    filterMbEdgeTap(y_mb + r * width, 1, interior_limit, mb_blimit, hev_thresh);
                }
                for (int r = 0; r < 8; r++) {
                    filterMbEdgeTap(u_mb + r * uv_w, 1, interior_limit, mb_blimit, hev_thresh);
                    filterMbEdgeTap(v_mb + r * uv_w, 1, interior_limit, mb_blimit, hev_thresh);
                }
            }
            // Internal vertical subblock edges (x=4, 8, 12 for Y; x=4 for UV)
            for (int sx = 4; sx < 16; sx += 4) {
                for (int r = 0; r < 16; r++) {
                    filterTap(y_mb + r * width + sx, 1, interior_limit, sb_blimit, hev_thresh);
                }
            }
            for (int r = 0; r < 8; r++) {
                filterTap(u_mb + r * uv_w + 4, 1, interior_limit, sb_blimit, hev_thresh);
                filterTap(v_mb + r * uv_w + 4, 1, interior_limit, sb_blimit, hev_thresh);
            }

            // Horizontal MB edge (top edge)
            if (mby > 0) {
                for (int c = 0; c < 16; c++) {
                    filterMbEdgeTap(y_mb + c, width, interior_limit, mb_blimit, hev_thresh);
                }
                for (int c = 0; c < 8; c++) {
                    filterMbEdgeTap(u_mb + c, uv_w, interior_limit, mb_blimit, hev_thresh);
                    filterMbEdgeTap(v_mb + c, uv_w, interior_limit, mb_blimit, hev_thresh);
                }
            }
            // Internal horizontal subblock edges
            for (int sy = 4; sy < 16; sy += 4) {
                for (int c = 0; c < 16; c++) {
                    filterTap(y_mb + sy * width + c, width, interior_limit, sb_blimit, hev_thresh);
                }
            }
            for (int c = 0; c < 8; c++) {
                filterTap(u_mb + 4 * uv_w + c, uv_w, interior_limit, sb_blimit, hev_thresh);
                filterTap(v_mb + 4 * uv_w + c, uv_w, interior_limit, sb_blimit, hev_thresh);
            }
        }
    }
}

// SIMD128 frame plane SAD & FNV-1a digest over decoded macroblock strip
ulong simdFrameDigest(const(ubyte)* y_plane, const(ubyte)* u_plane, const(ubyte)* v_plane,
                      int width, int height) {
    ulong h = 14695981039346656037UL;
    int y_bytes = width * height;
    int uv_bytes = (width >> 1) * (height >> 1);

    int4 acc = 0;
    for (int i = 0; i + 16 <= y_bytes; i += 16) {
        ubyte16 v = loadUnaligned!ubyte16(y_plane + i);
        int4 s = void;
        s[0] = cast(int)v[0] + cast(int)v[4] + cast(int)v[8] + cast(int)v[12];
        s[1] = cast(int)v[1] + cast(int)v[5] + cast(int)v[9] + cast(int)v[13];
        s[2] = cast(int)v[2] + cast(int)v[6] + cast(int)v[10] + cast(int)v[14];
        s[3] = cast(int)v[3] + cast(int)v[7] + cast(int)v[11] + cast(int)v[15];
        acc = acc + s;
        if ((i & 63) == 0) {
            ulong word = (cast(ulong)v[0]) | (cast(ulong)v[3] << 8) |
                         (cast(ulong)v[7] << 16) | (cast(ulong)v[11] << 24) |
                         (cast(ulong)v[15] << 32);
            h = (h ^ word) * 1099511628211UL;
        }
    }
    foreach (k; 0 .. 4) {
        h = (h ^ cast(ulong)acc[k]) * 1099511628211UL;
    }

    ulong uv_sum = 0;
    for (int i = 0; i + 16 <= uv_bytes; i += 16) {
        ubyte16 vu = loadUnaligned!ubyte16(u_plane + i);
        ubyte16 vv = loadUnaligned!ubyte16(v_plane + i);
        ubyte16 mx = vu ^ vv;
        uv_sum += cast(ulong)mx[0] + cast(ulong)mx[5] + cast(ulong)mx[10] + cast(ulong)mx[15];
        if ((i & 31) == 0) {
            h = (h ^ (cast(ulong)vu[0] | (cast(ulong)vv[0] << 8))) * 1099511628211UL;
        }
    }
    h = (h ^ uv_sum) * 1099511628211UL;
    return h;
}
