module pfordelta;

import bitpack;

const uint BLOCK_SIZE = 128u;
const uint MIN_INLIERS = 116u; // >= 90% of 128 elements (ignoring top ~10% outliers)

struct PForStats {
    uint compressed_bytes;
    uint bit_width;
    uint exception_count;
}

fn uint bit_width_u32(uint v) {
    uint w = 0u;
    while (v != 0u) {
        v >>= 1;
        w++;
    }
    return w;
}

fn PForStats encode_block(uint* input, char* output) {
    uint min_val = input[0];
    for (uint i = 1u; i < BLOCK_SIZE; i++) {
        if (input[i] < min_val) min_val = input[i];
    }

    uint[BLOCK_SIZE] deltas @noinit;
    uint[33] hist @noinit;
    for (uint k = 0u; k < 33u; k++) hist[k] = 0u;

    uint max_w = 0u;
    for (uint i = 0u; i < BLOCK_SIZE; i++) {
        uint d = input[i] - min_val;
        deltas[i] = d;
        uint w = bit_width_u32(d);
        hist[w]++;
        if (w > max_w) max_w = w;
    }

    uint chosen_b = 0u;
    if (max_w > 0u) {
        // Select smallest b in 1..32 covering >= MIN_INLIERS (ignoring top-10% outliers).
        // Use b >= 1 whenever any non-zero delta exists so linked offset slots work cleanly.
        uint covered = hist[0];
        for (uint b = 1u; b <= 32u; b++) {
            covered += hist[b];
            if (covered >= MIN_INLIERS || b == 32u) {
                chosen_b = b;
                break;
            }
        }
    }

    uint[BLOCK_SIZE] slots @noinit;
    uint[BLOCK_SIZE] exceptions @noinit;
    uint ex_count = 0u;
    uint first_ex = 255u;
    uint last_ex = 255u;

    if (chosen_b == 0u) {
        for (uint i = 0u; i < BLOCK_SIZE; i++) slots[i] = 0u;
    } else if (chosen_b == 32u) {
        for (uint i = 0u; i < BLOCK_SIZE; i++) slots[i] = deltas[i];
    } else {
        ulong limit = 1uL << chosen_b;
        uint max_jump = (uint)(limit - 1uL) + 1u; // stores (gap - 1) in b bits
        uint prev_ex = 255u;

        for (uint i = 0u; i < BLOCK_SIZE; i++) {
            ulong d = (ulong)deltas[i];
            bool is_true_ex = (d >= limit);
            bool is_forced_ex = (prev_ex != 255u) && ((i - prev_ex) >= max_jump);

            if (is_true_ex || is_forced_ex) {
                if (first_ex == 255u) {
                    first_ex = i;
                } else {
                    slots[prev_ex] = (i - prev_ex) - 1u;
                }
                exceptions[ex_count++] = deltas[i];
                slots[i] = 0u;
                prev_ex = i;
                last_ex = i;
            } else {
                slots[i] = deltas[i];
            }
        }
    }

    // 8-byte block header: min_val (4B), chosen_b (1B), first_ex (1B), last_ex (1B), ex_count (1B)
    bitpack::write_u32_le(output, min_val);
    output[4] = (char)chosen_b;
    output[5] = (char)first_ex;
    output[6] = (char)last_ex;
    output[7] = (char)ex_count;

    uint pos = 8u;
    pos += bitpack::pack_128(&slots[0], chosen_b, output + pos);
    for (uint e = 0u; e < ex_count; e++) {
        bitpack::write_u32_le(output + pos, exceptions[e]);
        pos += 4u;
    }

    PForStats st;
    st.compressed_bytes = pos;
    st.bit_width = chosen_b;
    st.exception_count = ex_count;
    return st;
}

fn int decode_block(char* input, uint input_len, uint* output) {
    if (input_len < 8u) return -1;

    uint min_val = bitpack::read_u32_le(input);
    uint b = (uint)input[4];
    uint first_ex = (uint)input[5];
    uint last_ex = (uint)input[6];
    uint ex_count = (uint)input[7];

    if (b > 32u || ex_count > BLOCK_SIZE) return -2;

    uint packed_bytes = b * 16u;
    uint expected_len = 8u + packed_bytes + ex_count * 4u;
    if (input_len < expected_len) return -3;

    if (b == 0u) {
        if (ex_count != 0u) return -4;
        for (uint i = 0u; i < BLOCK_SIZE; i++) output[i] = min_val;
        return (int)expected_len;
    }

    uint[BLOCK_SIZE] slots @noinit;
    bitpack::unpack_128(input + 8u, b, &slots[0]);

    for (uint i = 0u; i < BLOCK_SIZE; i++) {
        output[i] = min_val + slots[i];
    }

    if (ex_count > 0u) {
        if (first_ex >= BLOCK_SIZE || last_ex >= BLOCK_SIZE) return -5;
        char* ex_ptr = input + 8u + packed_bytes;
        uint idx = first_ex;
        uint ex_pos = 0u;

        while (true) {
            if (idx >= BLOCK_SIZE || ex_pos >= ex_count) return -6;
            uint step = slots[idx];
            uint patch_delta = bitpack::read_u32_le(ex_ptr + ex_pos * 4u);
            output[idx] = min_val + patch_delta;
            ex_pos++;
            if (idx == last_ex) break;
            idx += step + 1u;
        }
        if (ex_pos != ex_count) return -7;
    }

    return (int)expected_len;
}
