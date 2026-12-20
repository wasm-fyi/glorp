module lut;

struct MaskLutEntry {
    char[16] perm;
    char count;
    char consumed;
    char has_long5;
    char pad;
}

MaskLutEntry[4096] mv_lut;
bool mv_lut_ready = false;

fn void init_masked_vbyte_lut() {
    if (mv_lut_ready) return;
    for (uint m = 0; m < 4096; m++) {
        // Initialize perm to 0x80 (produces 0 in i8x16.swizzle)
        for (int k = 0; k < 16; k++) {
            mv_lut[m].perm[k] = (char)0x80;
        }
        mv_lut[m].count = 0;
        mv_lut[m].consumed = 0;
        mv_lut[m].has_long5 = 0;
        mv_lut[m].pad = 0;

        int pos = 0;
        int decoded = 0;
        while (pos < 12 && decoded < 4) {
            int start = pos;
            while (pos < 12 && ((m >> pos) & 1) != 0) {
                pos++;
            }
            if (pos >= 12) {
                // Incomplete varint at end of 12-bit window
                if (decoded == 0) {
                    mv_lut[m].has_long5 = 1;
                }
                break;
            }
            int vlen = pos - start + 1;
            if (vlen > 4) {
                // 5-byte varint encountered: handle via scalar fallback if first, else stop before it
                if (decoded == 0) {
                    mv_lut[m].has_long5 = 1;
                }
                break;
            }
            for (int b = 0; b < vlen; b++) {
                mv_lut[m].perm[decoded * 4 + b] = (char)(start + b);
            }
            decoded++;
            pos++;
            mv_lut[m].consumed = (char)pos;
        }
        mv_lut[m].count = (char)decoded;
    }
    mv_lut_ready = true;
}
