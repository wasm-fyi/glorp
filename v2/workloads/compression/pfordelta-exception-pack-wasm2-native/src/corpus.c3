module corpus;

fn uint xorshift32(uint* state) {
    uint x = *state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *state = x;
    return x;
}

fn void generate_frame(uint* buf, uint block_id) {
    uint rng = 0x4C11DB7u * (block_id + 1u);

    switch (block_id) {
        case 0:
            // Narrow 4-bit frame with 6% large outliers (exercises outlier exclusion + patching)
            for (uint i = 0u; i < 128u; i++) {
                uint base = 100000u + (xorshift32(&rng) & 15u);
                if ((i % 19u) == 5u) base += 50000u + (xorshift32(&rng) & 0xFFFFu);
                buf[i] = base;
            }
        case 1:
            // Constant frame (b = 0 edge case)
            for (uint i = 0u; i < 128u; i++) buf[i] = 0x12345678u;
        case 2:
            // Ultra-narrow b = 1 frame with sparse outliers (forces dummy linked-offset exceptions!)
            for (uint i = 0u; i < 128u; i++) {
                uint v = 5000u + (xorshift32(&rng) & 1u);
                if (i == 3u || i == 70u || i == 121u) v += 999999u;
                buf[i] = v;
            }
        case 3:
            // 7-bit frame with 12 outliers (exact 128 - 116 = 12 boundary)
            for (uint i = 0u; i < 128u; i++) {
                uint v = 42000u + (xorshift32(&rng) & 127u);
                if (i < 12u) v += 0x00800000u + i * 1337u;
                buf[i] = v;
            }
        case 4:
            // Inverted-index docID deltas (exponentially distributed with occasional huge gaps)
            for (uint i = 0u; i < 128u; i++) {
                uint d = 1u + (xorshift32(&rng) & 31u);
                if ((i & 31u) == 17u) d += 120000u;
                buf[i] = 1000u + d;
            }
        case 5:
            // 12-bit frame with mixed high-magnitude exceptions
            for (uint i = 0u; i < 128u; i++) {
                uint v = 0x10000000u + (xorshift32(&rng) & 0xFFFu);
                if ((i % 15u) == 0u) v += 0x0F000000u;
                buf[i] = v;
            }
        case 6:
            // 20-bit wide values with >10% outliers -> falls back cleanly to higher b / 32-bit
            for (uint i = 0u; i < 128u; i++) {
                buf[i] = (i < 20u) ? (0xF0000000u + i) : (xorshift32(&rng) & 0xFFFFFu);
            }
        default:
            // 3-bit frame with back-to-back exceptions
            for (uint i = 0u; i < 128u; i++) {
                uint v = 777u + (xorshift32(&rng) & 7u);
                if (i >= 40u && i < 48u) v += 80000u + i * 71u;
                buf[i] = v;
            }
    }
}
