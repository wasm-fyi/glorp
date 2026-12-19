module pippenger;

import core.stdc.string : memset;
import fe25519;
import edwards;

@nogc nothrow:

/// Pippenger bucket multi-scalar multiplication over 64 points with 4-bit windows (16 buckets).
/// Computes sum_{i=0..63} scalars[i] * points[i].
void pippenger_msm64(GeP3* out_pt, const(ubyte[32])* scalars, const(GeP3)* points, size_t n) {
    align(16) GeP3[16] buckets;
    GeP3 total;
    ge_zero(&total);

    // Process 64 windows of 4 bits from MSB (window 63) down to LSB (window 0).
    for (int win = 63; win >= 0; win--) {
        if (win < 63) {
            for (int d = 0; d < 4; d++) {
                ge_dbl(&total, &total);
            }
        }

        // Bulk-zero buckets, then initialize each bucket to extended Edwards identity (0, 1, 1, 0).
        memset(buckets.ptr, 0, GeP3.sizeof * 16);
        for (int b = 1; b < 16; b++) {
            buckets[b].Y = FE_ONE;
            buckets[b].Z = FE_ONE;
        }

        int byte_idx = win >> 1;
        int shift = (win & 1) * 4;

        for (size_t i = 0; i < n; i++) {
            uint digit = (scalars[i][byte_idx] >> shift) & 0xF;
            if (digit != 0) {
                ge_add(&buckets[digit], &buckets[digit], &points[i]);
            }
        }

        // Running-sum bucket reduction: sum_{k=1}^{15} k * buckets[k]
        GeP3 running, win_sum;
        ge_zero(&running);
        ge_zero(&win_sum);
        for (int k = 15; k >= 1; k--) {
            ge_add(&running, &running, &buckets[k]);
            ge_add(&win_sum, &win_sum, &running);
        }
        ge_add(&total, &total, &win_sum);
    }

    ge_copy(out_pt, &total);
}
