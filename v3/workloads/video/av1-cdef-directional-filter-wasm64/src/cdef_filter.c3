module cdef_filter;

import frame_gen;
import cdef_dir;

// AV1 CDEF tap offsets [dir][k=0..1] in (dy, dx) pairs
const int[2][2][8] CDEF_DIRS = {
    { { -1,  1 }, { -2,  2 } }, // dir 0: 45 deg
    { {  0,  1 }, { -1,  2 } }, // dir 1: 27/63 deg
    { {  0,  1 }, {  0,  2 } }, // dir 2: 0/90 deg (horizontal taps)
    { {  0,  1 }, {  1,  2 } }, // dir 3
    { {  1,  1 }, {  2,  2 } }, // dir 4: 135 deg
    { {  1,  0 }, {  2,  1 } }, // dir 5
    { {  1,  0 }, {  2,  0 } }, // dir 6: vertical taps
    { {  1,  0 }, {  2, -1 } }  // dir 7
};

const int[2] PRI_TAPS = { 4, 2 };
const int[2] SEC_TAPS = { 2, 1 };

fn int floor_log2(int x) @inline {
    int l = 0;
    while (x > 1) {
        x >>= 1;
        l++;
    }
    return l;
}

fn int constrain(int diff, int threshold, int damping) @inline {
    if (threshold == 0) return 0;
    int adiff = diff < 0 ? -diff : diff;
    if (adiff >= frame_gen::CDEF_VERY_LARGE / 2) return 0;
    int shift = damping - floor_log2(threshold);
    if (shift < 0) shift = 0;
    int v = threshold - (adiff >> shift);
    if (v <= 0) return 0;
    int mag = adiff < v ? adiff : v;
    return diff < 0 ? -mag : mag;
}

fn void filter_block_8x8(short* src, short* dst, int stride, int dir, int pri_strength, int sec_strength, int damping) {
    int s1 = (dir + 2) & 7;
    int s2 = (dir + 6) & 7;

    int dy0 = CDEF_DIRS[dir][0][0];
    int dx0 = CDEF_DIRS[dir][0][1];
    int dy1 = CDEF_DIRS[dir][1][0];
    int dx1 = CDEF_DIRS[dir][1][1];

    int s1_dy0 = CDEF_DIRS[s1][0][0];
    int s1_dx0 = CDEF_DIRS[s1][0][1];
    int s1_dy1 = CDEF_DIRS[s1][1][0];
    int s1_dx1 = CDEF_DIRS[s1][1][1];

    int s2_dy0 = CDEF_DIRS[s2][0][0];
    int s2_dx0 = CDEF_DIRS[s2][0][1];
    int s2_dy1 = CDEF_DIRS[s2][1][0];
    int s2_dx1 = CDEF_DIRS[s2][1][1];

    for (int i = 0; i < 8; i++) {
        for (int j = 0; j < 8; j += 4) {
            int[<4>] sum = { 0, 0, 0, 0 };
            int[<4>] max_v;
            int[<4>] min_v;

            for (int lane = 0; lane < 4; lane++) {
                int c = j + lane;
                int x = (int)src[i * stride + c];
                int mx = x;
                int mn = x;

                int acc = 0;
                // Primary distance 1 (2 taps)
                int p0a = (int)src[(i + dy0) * stride + (c + dx0)];
                int p0b = (int)src[(i - dy0) * stride + (c - dx0)];
                acc += PRI_TAPS[0] * constrain(p0a - x, pri_strength, damping);
                acc += PRI_TAPS[0] * constrain(p0b - x, pri_strength, damping);

                // Primary distance 2 (2 taps)
                int p1a = (int)src[(i + dy1) * stride + (c + dx1)];
                int p1b = (int)src[(i - dy1) * stride + (c - dx1)];
                acc += PRI_TAPS[1] * constrain(p1a - x, pri_strength, damping);
                acc += PRI_TAPS[1] * constrain(p1b - x, pri_strength, damping);

                // Secondary orthogonal taps (8 taps)
                int q0a = (int)src[(i + s1_dy0) * stride + (c + s1_dx0)];
                int q0b = (int)src[(i - s1_dy0) * stride + (c - s1_dx0)];
                int q1a = (int)src[(i + s1_dy1) * stride + (c + s1_dx1)];
                int q1b = (int)src[(i - s1_dy1) * stride + (c - s1_dx1)];
                int r0a = (int)src[(i + s2_dy0) * stride + (c + s2_dx0)];
                int r0b = (int)src[(i - s2_dy0) * stride + (c - s2_dx0)];
                int r1a = (int)src[(i + s2_dy1) * stride + (c + s2_dx1)];
                int r1b = (int)src[(i - s2_dy1) * stride + (c - s2_dx1)];

                acc += SEC_TAPS[0] * constrain(q0a - x, sec_strength, damping);
                acc += SEC_TAPS[0] * constrain(q0b - x, sec_strength, damping);
                acc += SEC_TAPS[1] * constrain(q1a - x, sec_strength, damping);
                acc += SEC_TAPS[1] * constrain(q1b - x, sec_strength, damping);
                acc += SEC_TAPS[0] * constrain(r0a - x, sec_strength, damping);
                acc += SEC_TAPS[0] * constrain(r0b - x, sec_strength, damping);
                acc += SEC_TAPS[1] * constrain(r1a - x, sec_strength, damping);
                acc += SEC_TAPS[1] * constrain(r1b - x, sec_strength, damping);

                // Clamp filtered result to local min/max (skipping sentinel border)
                int[12] nbrs = { p0a, p0b, p1a, p1b, q0a, q0b, q1a, q1b, r0a, r0b, r1a, r1b };
                for (int n = 0; n < 12; n++) {
                    int nv = nbrs[n];
                    if (nv < frame_gen::CDEF_VERY_LARGE / 2) {
                        if (nv > mx) mx = nv;
                        if (nv < mn) mn = nv;
                    }
                }

                // AV1 rounding: x + ((8 + acc - (acc < 0)) >> 4)
                int res = x + ((8 + acc - (acc < 0 ? 1 : 0)) >> 4);
                sum[lane] = res;
                max_v[lane] = mx;
                min_v[lane] = mn;
            }

            // SIMD128 vector clamp to [min_v, max_v] and [0, 255]
            for (int lane = 0; lane < 4; lane++) {
                int v = sum[lane];
                if (v < min_v[lane]) v = min_v[lane];
                if (v > max_v[lane]) v = max_v[lane];
                dst[i * stride + j + lane] = (short)frame_gen::clamp_u8(v);
            }
        }
    }
}

fn ulong run_cdef_frame(int base_pri, int base_sec, int damping) {
    ulong h = frame_gen::fnv1a_init();
    long sse_before = 0;
    long sse_after = 0;

    for (int by = 0; by < frame_gen::H; by += 8) {
        for (int bx = 0; bx < frame_gen::W; bx += 8) {
            int off = (by + frame_gen::PAD) * frame_gen::STRIDE + (bx + frame_gen::PAD);
            int var_val = 0;
            int dir = cdef_dir::find_dir_8x8(&frame_gen::src_buf[off], frame_gen::STRIDE, &var_val);

            // AV1 variance-adaptive primary strength adjustment
            int adj = 4 + ((var_val >> 6) < 12 ? (var_val >> 6) : 12);
            int pri = (base_pri * adj + 8) >> 4;
            if (pri < 1 && base_pri > 0) pri = 1;

            filter_block_8x8(&frame_gen::src_buf[off], &frame_gen::dst_buf[off], frame_gen::STRIDE, dir, pri, base_sec, damping);

            h = frame_gen::fnv1a_u64(h, (ulong)dir);
            h = frame_gen::fnv1a_u64(h, (ulong)var_val);
        }
    }

    for (int y = 0; y < frame_gen::H; y++) {
        for (int x = 0; x < frame_gen::W; x++) {
            int idx = (y + frame_gen::PAD) * frame_gen::STRIDE + (x + frame_gen::PAD);
            int ref = (int)frame_gen::clean_ref[idx];
            int db = (int)frame_gen::src_buf[idx] - ref;
            int da = (int)frame_gen::dst_buf[idx] - ref;
            sse_before += (long)(db * db);
            sse_after += (long)(da * da);
            if (((x + y) & 7) == 0) {
                h = frame_gen::fnv1a_u64(h, (ulong)frame_gen::dst_buf[idx]);
            }
        }
    }

    h = frame_gen::fnv1a_u64(h, (ulong)sse_before);
    h = frame_gen::fnv1a_u64(h, (ulong)sse_after);
    return h;
}
