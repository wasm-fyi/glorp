module rice_coder;

import bitstream;
import dct8x8;

// SMPTE RDD 36 ProRes adaptive DC / AC Run / AC Level codebook tables
// Codebook packed as (k_exp << 4) | (k_switch << 2) | k_rice
immutable ubyte[7] PRORES_DC_CB = [
    0x04, // (0,1,0)
    0x15, // (1,1,1)
    0x25, // (2,1,1)
    0x26, // (2,1,2)
    0x36, // (3,1,2)
    0x47, // (4,1,3)
    0x57  // (5,1,3)
];

immutable ubyte[16] PRORES_RUN_TO_CB = [
    0x14, 0x14, 0x15, 0x15, 0x25, 0x25, 0x25, 0x25,
    0x26, 0x26, 0x26, 0x26, 0x36, 0x36, 0x36, 0x37
];

immutable ubyte[10] PRORES_LEV_TO_CB = [
    0x04, 0x14, 0x15, 0x25, 0x25, 0x26, 0x26, 0x36, 0x37, 0x47
];

private int dcToCbIdx(int prev_abs_dc) {
    if (prev_abs_dc == 0) return 0;
    if (prev_abs_dc == 1) return 1;
    if (prev_abs_dc == 2) return 2;
    if (prev_abs_dc <= 4) return 3;
    if (prev_abs_dc <= 8) return 4;
    if (prev_abs_dc <= 16) return 5;
    return 6;
}

void encodeDcCoeffs(BitWriter* bw, const(int)* blocks, int num_blocks) {
    // First DC coded as signed zigzag with codebook 5
    int prev_dc = blocks[0];
    encodeCodeword(bw, cast(uint)toSignedZigzag(prev_dc), PRORES_DC_CB[5]);

    int prev_diff_abs = 2;
    for (int b = 1; b < num_blocks; b++) {
        int cur = blocks[b * 64];
        int diff = cur - prev_dc;
        ubyte cb = PRORES_DC_CB[dcToCbIdx(prev_diff_abs)];
        encodeCodeword(bw, cast(uint)toSignedZigzag(diff), cb);
        prev_dc = cur;
        prev_diff_abs = (diff >= 0) ? diff : -diff;
    }
}

void decodeDcCoeffs(BitReader* br, int* blocks, int num_blocks) {
    int prev_dc = fromSignedZigzag(cast(int)decodeCodeword(br, PRORES_DC_CB[5]));
    blocks[0] = prev_dc;

    int prev_diff_abs = 2;
    for (int b = 1; b < num_blocks; b++) {
        ubyte cb = PRORES_DC_CB[dcToCbIdx(prev_diff_abs)];
        int diff = fromSignedZigzag(cast(int)decodeCodeword(br, cb));
        int cur = prev_dc + diff;
        blocks[b * 64] = cur;
        prev_dc = cur;
        prev_diff_abs = (diff >= 0) ? diff : -diff;
    }
}

// Interleaved AC coding across blocks in the slice (ProRes scan-line order)
void encodeAcCoeffs(BitWriter* bw, const(int)* blocks, int num_blocks) {
    int prev_run = 4;
    int prev_lev = 2;
    int run = 0;

    for (int pos = 1; pos < 64; pos++) {
        int zz = PRORES_PROG_SCAN[pos];
        for (int b = 0; b < num_blocks; b++) {
            int val = blocks[b * 64 + zz];
            if (val == 0) {
                run++;
            } else {
                ubyte rcb = PRORES_RUN_TO_CB[(prev_run < 15) ? prev_run : 15];
                ubyte lcb = PRORES_LEV_TO_CB[(prev_lev < 9) ? prev_lev : 9];
                encodeCodeword(bw, cast(uint)run, rcb);

                int sign_bit = (val < 0) ? 1 : 0;
                int abs_val = (val < 0) ? -val : val;
                encodeCodeword(bw, cast(uint)(abs_val - 1), lcb);
                bw.putBits(cast(uint)sign_bit, 1);

                prev_run = run;
                prev_lev = abs_val;
                run = 0;
            }
        }
    }
}

void decodeAcCoeffs(BitReader* br, int* blocks, int num_blocks, int slice_end_bits, int start_bit_pos) {
    for (int b = 0; b < num_blocks; b++) {
        for (int pos = 1; pos < 64; pos++) {
            blocks[b * 64 + pos] = 0;
        }
    }

    int prev_run = 4;
    int prev_lev = 2;
    int pos = 1;
    int b = 0;
    int total_ac_slots = 63 * num_blocks;
    int cursor = 0;

    while (cursor < total_ac_slots) {
        int bits_consumed = br.byte_pos * 8 - br.bits_left - start_bit_pos;
        if (bits_consumed >= slice_end_bits) {
            break;
        }
        ubyte rcb = PRORES_RUN_TO_CB[(prev_run < 15) ? prev_run : 15];
        ubyte lcb = PRORES_LEV_TO_CB[(prev_lev < 9) ? prev_lev : 9];

        int run = cast(int)decodeCodeword(br, rcb);
        cursor += run;
        if (cursor >= total_ac_slots) {
            break;
        }
        int abs_val = cast(int)decodeCodeword(br, lcb) + 1;
        int sign_bit = cast(int)br.getBit();
        int level = (sign_bit != 0) ? -abs_val : abs_val;

        pos = 1 + (cursor / num_blocks);
        b = cursor % num_blocks;
        int zz = PRORES_PROG_SCAN[pos];
        blocks[b * 64 + zz] = level;

        prev_run = run;
        prev_lev = abs_val;
        cursor++;
    }
}
