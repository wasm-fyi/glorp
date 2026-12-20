module transform;

import core.simd;
import ldc.simd;

@nogc nothrow:

// RFC 6386 Section 14.3 2nd-order 4x4 Walsh-Hadamard Transform (WHT)
void forwardWht4x4(const(short)* input, short* output) {
    int[16] tmp = 0;
    for (int i = 0; i < 4; i++) {
        int a0 = input[i * 4 + 0] + input[i * 4 + 3];
        int a1 = input[i * 4 + 1] + input[i * 4 + 2];
        int a2 = input[i * 4 + 1] - input[i * 4 + 2];
        int a3 = input[i * 4 + 0] - input[i * 4 + 3];
        tmp[i * 4 + 0] = a0 + a1;
        tmp[i * 4 + 1] = a2 + a3;
        tmp[i * 4 + 2] = a0 - a1;
        tmp[i * 4 + 3] = a3 - a2;
    }
    for (int i = 0; i < 4; i++) {
        int b0 = tmp[0 + i] + tmp[12 + i];
        int b1 = tmp[4 + i] + tmp[8 + i];
        int b2 = tmp[4 + i] - tmp[8 + i];
        int b3 = tmp[0 + i] - tmp[12 + i];
        output[0 + i]  = cast(short)((b0 + b1 + (b0 + b1 < 0 ? 0 : 1)) >> 1);
        output[4 + i]  = cast(short)((b2 + b3 + (b2 + b3 < 0 ? 0 : 1)) >> 1);
        output[8 + i]  = cast(short)((b0 - b1 + (b0 - b1 < 0 ? 0 : 1)) >> 1);
        output[12 + i] = cast(short)((b3 - b2 + (b3 - b2 < 0 ? 0 : 1)) >> 1);
    }
}

void inverseWht4x4(const(short)* input, short* output) {
    int[16] tmp = 0;
    for (int i = 0; i < 4; i++) {
        int a1 = input[i + 0]  + input[i + 12];
        int b1 = input[i + 4]  + input[i + 8];
        int c1 = input[i + 4]  - input[i + 8];
        int d1 = input[i + 0]  - input[i + 12];
        tmp[i + 0]  = a1 + b1;
        tmp[i + 4]  = c1 + d1;
        tmp[i + 8]  = a1 - b1;
        tmp[i + 12] = d1 - c1;
    }
    for (int i = 0; i < 4; i++) {
        int a1 = tmp[i * 4 + 0] + tmp[i * 4 + 3];
        int b1 = tmp[i * 4 + 1] + tmp[i * 4 + 2];
        int c1 = tmp[i * 4 + 1] - tmp[i * 4 + 2];
        int d1 = tmp[i * 4 + 0] - tmp[i * 4 + 3];
        int a2 = a1 + b1;
        int b2 = c1 + d1;
        int c2 = a1 - b1;
        int d2 = d1 - c1;
        output[i * 4 + 0] = cast(short)((a2 + 3) >> 3);
        output[i * 4 + 1] = cast(short)((b2 + 3) >> 3);
        output[i * 4 + 2] = cast(short)((c2 + 3) >> 3);
        output[i * 4 + 3] = cast(short)((d2 + 3) >> 3);
    }
}

// RFC 6386 Section 14.2 4x4 Inverse & Forward DCT constants
enum int COSPI8SQRT2MINUS1 = 20091;
enum int SINPI8SQRT2 = 35468;

void forwardDct4x4(const(short)* input, short* output) {
    int[16] tmp = 0;
    for (int i = 0; i < 4; i++) {
        int a1 = (input[i * 4 + 0] + input[i * 4 + 3]) * 8;
        int b1 = (input[i * 4 + 1] + input[i * 4 + 2]) * 8;
        int c1 = (input[i * 4 + 1] - input[i * 4 + 2]) * 8;
        int d1 = (input[i * 4 + 0] - input[i * 4 + 3]) * 8;
        tmp[i * 4 + 0] = a1 + b1;
        tmp[i * 4 + 2] = a1 - b1;
        tmp[i * 4 + 1] = (c1 * 2217 + d1 * 5352 + 14500) >> 12;
        tmp[i * 4 + 3] = (d1 * 2217 - c1 * 5352 + 7500) >> 12;
    }
    for (int i = 0; i < 4; i++) {
        int a1 = tmp[0 + i] + tmp[12 + i];
        int b1 = tmp[4 + i] + tmp[8 + i];
        int c1 = tmp[4 + i] - tmp[8 + i];
        int d1 = tmp[0 + i] - tmp[12 + i];
        output[0 + i]  = cast(short)((a1 + b1 + 7) >> 4);
        output[8 + i]  = cast(short)((a1 - b1 + 7) >> 4);
        output[4 + i]  = cast(short)((((c1 * 2217 + d1 * 5352 + 12000) >> 16) + (d1 != 0 ? 1 : 0)));
        output[12 + i] = cast(short)((d1 * 2217 - c1 * 5352 + 51000) >> 16);
    }
}

void inverseDct4x4(const(short)* input, short* output) {
    int[16] tmp = 0;
    for (int i = 0; i < 4; i++) {
        int a1 = input[0 + i] + input[8 + i];
        int b1 = input[0 + i] - input[8 + i];
        int t1 = (input[4 + i] * SINPI8SQRT2) >> 16;
        int t2 = input[12 + i] + ((input[12 + i] * COSPI8SQRT2MINUS1) >> 16);
        int c1 = t1 - t2;
        t1 = input[4 + i] + ((input[4 + i] * COSPI8SQRT2MINUS1) >> 16);
        t2 = (input[12 + i] * SINPI8SQRT2) >> 16;
        int d1 = t1 + t2;
        tmp[0 + i]  = a1 + d1;
        tmp[12 + i] = a1 - d1;
        tmp[4 + i]  = b1 + c1;
        tmp[8 + i]  = b1 - c1;
    }
    for (int i = 0; i < 4; i++) {
        int a1 = tmp[i * 4 + 0] + tmp[i * 4 + 2];
        int b1 = tmp[i * 4 + 0] - tmp[i * 4 + 2];
        int t1 = (tmp[i * 4 + 1] * SINPI8SQRT2) >> 16;
        int t2 = tmp[i * 4 + 3] + ((tmp[i * 4 + 3] * COSPI8SQRT2MINUS1) >> 16);
        int c1 = t1 - t2;
        t1 = tmp[i * 4 + 1] + ((tmp[i * 4 + 1] * COSPI8SQRT2MINUS1) >> 16);
        t2 = (tmp[i * 4 + 3] * SINPI8SQRT2) >> 16;
        int d1 = t1 + t2;
        output[i * 4 + 0] = cast(short)((a1 + d1 + 4) >> 3);
        output[i * 4 + 3] = cast(short)((a1 - d1 + 4) >> 3);
        output[i * 4 + 1] = cast(short)((b1 + c1 + 4) >> 3);
        output[i * 4 + 2] = cast(short)((b1 - c1 + 4) >> 3);
    }
}

// SIMD128 4x4 residual add + clamp [0..255]
void addResidual4x4Simd(ubyte* dst, int stride, const(short)* res) {
    for (int r = 0; r < 4; r++) {
        ubyte* row = dst + r * stride;
        int4 pred = void;
        pred[0] = cast(int)row[0];
        pred[1] = cast(int)row[1];
        pred[2] = cast(int)row[2];
        pred[3] = cast(int)row[3];
        int4 rvec = void;
        rvec[0] = cast(int)res[r * 4 + 0];
        rvec[1] = cast(int)res[r * 4 + 1];
        rvec[2] = cast(int)res[r * 4 + 2];
        rvec[3] = cast(int)res[r * 4 + 3];
        int4 sum = pred + rvec;
        foreach (i; 0 .. 4) {
            int v = sum[i];
            if (v < 0) v = 0;
            else if (v > 255) v = 255;
            row[i] = cast(ubyte)v;
        }
    }
}

// Intra 16x16 / 8x8 prediction (DC=0, V=1, H=2, TM=3)
void predictIntraBlock(ubyte* dst, int stride, int size, int mbx, int mby, int mode) {
    if (mode == 1 && mby > 0) {
        // V_PRED
        const(ubyte)* above = dst - stride;
        for (int y = 0; y < size; y++) {
            for (int x = 0; x < size; x++) dst[y * stride + x] = above[x];
        }
        return;
    }
    if (mode == 2 && mbx > 0) {
        // H_PRED
        for (int y = 0; y < size; y++) {
            ubyte lv = dst[y * stride - 1];
            for (int x = 0; x < size; x++) dst[y * stride + x] = lv;
        }
        return;
    }
    if (mode == 3 && mbx > 0 && mby > 0) {
        // TM_PRED
        int tl = cast(int)dst[-stride - 1];
        for (int y = 0; y < size; y++) {
            int lv = cast(int)dst[y * stride - 1];
            for (int x = 0; x < size; x++) {
                int v = lv + cast(int)dst[-stride + x] - tl;
                if (v < 0) v = 0;
                else if (v > 255) v = 255;
                dst[y * stride + x] = cast(ubyte)v;
            }
        }
        return;
    }
    // DC_PRED
    int sum = 0;
    int shift = 0;
    if (mby > 0) {
        for (int x = 0; x < size; x++) sum += dst[-stride + x];
        shift++;
    }
    if (mbx > 0) {
        for (int y = 0; y < size; y++) sum += dst[y * stride - 1];
        shift++;
    }
    ubyte dc = 128;
    if (shift == 1) {
        dc = cast(ubyte)((sum + (size >> 1)) / size);
    } else if (shift == 2) {
        dc = cast(ubyte)((sum + size) / (size * 2));
    }
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) dst[y * stride + x] = dc;
    }
}

// Half-pel / quarter-pel 6-tap motion compensation (RFC 6386 Section 12)
void predictInterBlock(ubyte* dst, int dst_stride, const(ubyte)* ref_plane,
                       int ref_stride, int width, int height, int bx, int by,
                       int size, int mvx, int mvy) {
    // mvx, mvy in quarter-pel units
    int ix = bx + (mvx >> 2);
    int iy = by + (mvy >> 2);
    int fx = mvx & 3;
    int fy = mvy & 3;

    static immutable short[8][4] SUBPEL_FILTERS = [
        [0,  0, 128,   0,   0,  0, 0, 0],
        [0, -6, 123,  12,  -1,  0, 0, 0],
        [2, -11, 108, 36,  -8,  1, 0, 0],
        [0, -9,  93,  50,  -6,  0, 0, 0]
    ];

    short[24 * 16] tmp = 0;
    const(short)* hfilt = SUBPEL_FILTERS[fx].ptr;
    const(short)* vfilt = SUBPEL_FILTERS[fy].ptr;

    // Horizontal pass (size + 5 rows for vertical 6-tap)
    for (int y = -2; y < size + 3; y++) {
        int ry = iy + y;
        if (ry < 0) ry = 0;
        else if (ry >= height) ry = height - 1;
        for (int x = 0; x < size; x++) {
            int acc = 64;
            for (int k = 0; k < 6; k++) {
                int rx = ix + x + k - 2;
                if (rx < 0) rx = 0;
                else if (rx >= width) rx = width - 1;
                acc += cast(int)ref_plane[ry * ref_stride + rx] * hfilt[k];
            }
            int v = acc >> 7;
            if (v < 0) v = 0;
            else if (v > 255) v = 255;
            tmp[(y + 2) * size + x] = cast(short)v;
        }
    }

    // Vertical pass
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            int acc = 64;
            for (int k = 0; k < 6; k++) {
                acc += cast(int)tmp[(y + k) * size + x] * vfilt[k];
            }
            int v = acc >> 7;
            if (v < 0) v = 0;
            else if (v > 255) v = 255;
            dst[y * dst_stride + x] = cast(ubyte)v;
        }
    }
}
