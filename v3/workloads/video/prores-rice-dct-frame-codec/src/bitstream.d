module bitstream;

struct BitWriter {
    ubyte* buf;
    int cap_bytes;
    int byte_pos;
    uint bit_buf;
    int bit_cnt;
    bool overflow;

    void init(ubyte* dst, int cap) {
        buf = dst;
        cap_bytes = cap;
        byte_pos = 0;
        bit_buf = 0;
        bit_cnt = 0;
        overflow = false;
    }

    void putBits(uint val, int nbits) {
        if (nbits <= 0) return;
        for (int i = nbits - 1; i >= 0; i--) {
            bit_buf = (bit_buf << 1) | ((val >> i) & 1u);
            bit_cnt++;
            if (bit_cnt == 8) {
                if (byte_pos < cap_bytes) {
                    buf[byte_pos++] = cast(ubyte)(bit_buf & 0xFFu);
                } else {
                    overflow = true;
                }
                bit_buf = 0;
                bit_cnt = 0;
            }
        }
    }

    void putUnaryZeros(int count) {
        for (int i = 0; i < count; i++) {
            putBits(0u, 1);
        }
    }

    int flush() {
        if (bit_cnt > 0) {
            uint padded = bit_buf << (8 - bit_cnt);
            if (byte_pos < cap_bytes) {
                buf[byte_pos++] = cast(ubyte)(padded & 0xFFu);
            } else {
                overflow = true;
            }
            bit_buf = 0;
            bit_cnt = 0;
        }
        return byte_pos;
    }
}

struct BitReader {
    const(ubyte)* buf;
    int len_bytes;
    int byte_pos;
    uint cur_byte;
    int bits_left;

    void init(const(ubyte)* src, int len) {
        buf = src;
        len_bytes = len;
        byte_pos = 0;
        cur_byte = 0;
        bits_left = 0;
    }

    uint getBit() {
        if (bits_left == 0) {
            if (byte_pos < len_bytes) {
                cur_byte = buf[byte_pos++];
            } else {
                cur_byte = 0;
            }
            bits_left = 8;
        }
        bits_left--;
        return (cur_byte >> bits_left) & 1u;
    }

    uint getBits(int nbits) {
        uint v = 0;
        for (int i = 0; i < nbits; i++) {
            v = (v << 1) | getBit();
        }
        return v;
    }
}

int toSignedZigzag(int v) {
    return (v >= 0) ? (v << 1) : ((-v << 1) - 1);
}

int fromSignedZigzag(int u) {
    return ((u & 1) == 0) ? (u >> 1) : -((u + 1) >> 1);
}

// SMPTE RDD 36 hybrid Rice / Exp-Golomb codeword encoder
// Parameters packed in codebook byte: (k_exp << 4) | (k_switch << 2) | k_rice
void encodeCodeword(BitWriter* bw, uint val, ubyte cb) {
    int k_rice = cb & 0x03;
    int k_switch = (cb >> 2) & 0x03;
    int k_exp = (cb >> 4) & 0x07;

    uint rice_thresh = (cast(uint)(k_switch + 1)) << k_rice;
    if (val < rice_thresh) {
        int q = cast(int)(val >> k_rice);
        bw.putUnaryZeros(q);
        bw.putBits(1u, 1);
        if (k_rice > 0) {
            bw.putBits(val & ((1u << k_rice) - 1u), k_rice);
        }
    } else {
        // Switch prefix (k_switch + 1 zeros) followed by Exp-Golomb(k_exp)
        bw.putUnaryZeros(k_switch + 1);
        uint rem = val - rice_thresh;
        uint adjusted = rem + (1u << k_exp);
        int bit_len = 0;
        uint tmp = adjusted;
        while (tmp > 0) {
            bit_len++;
            tmp >>= 1;
        }
        int leading_zeros = bit_len - 1 - k_exp;
        bw.putUnaryZeros(leading_zeros);
        bw.putBits(1u, 1);
        bw.putBits(adjusted & ((1u << (bit_len - 1)) - 1u), bit_len - 1);
    }
}

uint decodeCodeword(BitReader* br, ubyte cb) {
    int k_rice = cb & 0x03;
    int k_switch = (cb >> 2) & 0x03;
    int k_exp = (cb >> 4) & 0x07;

    int zeros = 0;
    while (zeros <= k_switch && br.getBit() == 0u) {
        zeros++;
    }
    if (zeros <= k_switch) {
        uint rem = (k_rice > 0) ? br.getBits(k_rice) : 0u;
        return (cast(uint)zeros << k_rice) | rem;
    } else {
        int exp_zeros = 0;
        while (exp_zeros < 24 && br.getBit() == 0u) {
            exp_zeros++;
        }
        int suffix_bits = exp_zeros + k_exp;
        uint suffix = (suffix_bits > 0) ? br.getBits(suffix_bits) : 0u;
        uint adjusted = (1u << suffix_bits) | suffix;
        uint rice_thresh = (cast(uint)(k_switch + 1)) << k_rice;
        return rice_thresh + adjusted - (1u << k_exp);
    }
}
