module adler32;

import types;

const uint ADLER_BASE = 65521;
const uint NMAX = 5552;

fn uint adler32_scalar(char* data, uint len) {
    uint s1 = 1;
    uint s2 = 0;
    for (uint i = 0; i < len; i++) {
        s1 = (s1 + (uint)data[i]) % ADLER_BASE;
        s2 = (s2 + s1) % ADLER_BASE;
    }
    return (s2 << 16) | s1;
}

// Vectorized Adler-32 processing 16-byte SIMD chunks with deferred modulo.
// Note:
//   sum_{k=0}^{15} s2_k = 16*s1 + sum_{k=0}^{15} (16 - k) * x_k
fn uint adler32_simd(char* data, uint len) {
    uint s1 = 1;
    uint s2 = 0;
    uint idx = 0;

    while (idx + 16 <= len) {
        // Process blocks of at most 3840 bytes (240 * 16 <= NMAX=5552) before modulo
        uint block_bytes = len - idx;
        if (block_bytes > 3840) block_bytes = 3840;
        uint chunks = block_bytes / 16;

        types::Vec4u32 v_sum2 = { 0, 0, 0, 0 };

        for (uint c = 0; c < chunks; c++) {
            types::Vec16u8 b = *(types::Vec16u8*)&data[idx];
            // Accumulate s2 += 16 * s1 before adding current 16 bytes
            s2 += s1 * 16;

            // Accumulate 4 lanes of 4 bytes each
            types::Vec4u32 lane_sum;
            types::Vec4u32 lane_wsum;
            for (uint g = 0; g < 4; g++) {
                uint b0 = (uint)b[g * 4 + 0];
                uint b1 = (uint)b[g * 4 + 1];
                uint b2 = (uint)b[g * 4 + 2];
                uint b3 = (uint)b[g * 4 + 3];
                uint w0 = (uint)(16 - g * 4);
                lane_sum[g] = b0 + b1 + b2 + b3;
                lane_wsum[g] = w0 * b0 + (w0 - 1) * b1 + (w0 - 2) * b2 + (w0 - 3) * b3;
            }
            v_sum2 += lane_wsum;

            uint chunk_sum = lane_sum[0] + lane_sum[1] + lane_sum[2] + lane_sum[3];
            s1 += chunk_sum;
            idx += 16;
        }
        s2 += v_sum2[0] + v_sum2[1] + v_sum2[2] + v_sum2[3];

        s1 %= ADLER_BASE;
        s2 %= ADLER_BASE;
    }

    while (idx < len) {
        s1 += (uint)data[idx];
        s2 += s1;
        idx++;
    }

    s1 %= ADLER_BASE;
    s2 %= ADLER_BASE;
    return (s2 << 16) | s1;
}
