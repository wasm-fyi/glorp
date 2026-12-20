module bitpack;

fn void write_u32_le(char* dst, uint val) {
    dst[0] = (char)(val & 0xFFu);
    dst[1] = (char)((val >> 8) & 0xFFu);
    dst[2] = (char)((val >> 16) & 0xFFu);
    dst[3] = (char)((val >> 24) & 0xFFu);
}

fn uint read_u32_le(char* src) {
    return (uint)src[0]
        | ((uint)src[1] << 8)
        | ((uint)src[2] << 16)
        | ((uint)src[3] << 24);
}

// Packs 128 values of `bits` width (0..32) into `16 * bits` bytes (LSB-first).
fn uint pack_128(uint* src, uint bits, char* dst) {
    if (bits == 0u) return 0u;
    uint out_bytes = bits * 16u;

    if (bits == 32u) {
        for (uint i = 0u; i < 128u; i++) {
            write_u32_le(dst + i * 4u, src[i]);
        }
        return out_bytes;
    }

    ulong acc = 0uL;
    uint acc_bits = 0u;
    uint out_pos = 0u;
    ulong mask = (1uL << bits) - 1uL;

    for (uint i = 0u; i < 128u; i++) {
        acc |= ((ulong)src[i] & mask) << acc_bits;
        acc_bits += bits;
        while (acc_bits >= 8u) {
            dst[out_pos++] = (char)(acc & 0xFFuL);
            acc >>= 8;
            acc_bits -= 8u;
        }
    }
    if (acc_bits > 0u) {
        dst[out_pos++] = (char)(acc & 0xFFuL);
    }
    return out_pos;
}

// Unpacks 128 values of `bits` width (0..32) from `src` into `dst`.
fn uint unpack_128(char* src, uint bits, uint* dst) {
    if (bits == 0u) {
        for (uint i = 0u; i < 128u; i++) dst[i] = 0u;
        return 0u;
    }

    if (bits == 32u) {
        for (uint i = 0u; i < 128u; i++) {
            dst[i] = read_u32_le(src + i * 4u);
        }
        return 512u;
    }

    ulong acc = 0uL;
    uint acc_bits = 0u;
    uint in_pos = 0u;
    ulong mask = (1uL << bits) - 1uL;

    for (uint i = 0u; i < 128u; i++) {
        while (acc_bits < bits) {
            acc |= ((ulong)src[in_pos++]) << acc_bits;
            acc_bits += 8u;
        }
        dst[i] = (uint)(acc & mask);
        acc >>= bits;
        acc_bits -= bits;
    }
    return in_pos;
}
