module bool_coder;

@nogc nothrow:

// RFC 6386 Section 7 VP8 Boolean Arithmetic Decoder & Encoder
struct BoolDecoder {
@nogc nothrow:
    const(ubyte)* buf;
    size_t buf_len;
    size_t pos;
    uint value;
    uint range;
    int bit_count;

    void init(const(ubyte)* data, size_t len) {
        buf = data;
        buf_len = len;
        pos = 0;
        value = 0;
        range = 255;
        bit_count = -8;
        for (int shift = 24; shift >= 0; shift -= 8) {
            if (pos < buf_len) {
                value |= (cast(uint)buf[pos++]) << shift;
            }
        }
    }

    int readBool(ubyte prob) {
        uint split = 1 + (((range - 1) * cast(uint)prob) >> 8);
        uint bigsplit = split << 24;
        int bit = 0;
        if (value >= bigsplit) {
            bit = 1;
            range -= split;
            value -= bigsplit;
        } else {
            range = split;
        }
        while (range < 128) {
            value <<= 1;
            range <<= 1;
            if (++bit_count == 0) {
                bit_count = -8;
                if (pos < buf_len) {
                    value |= cast(uint)buf[pos++];
                }
            }
        }
        return bit;
    }

    int readLiteral(int bits) {
        int v = 0;
        for (int i = bits - 1; i >= 0; i--) {
            v = (v << 1) | readBool(128);
        }
        return v;
    }

    int readSigned(int bits) {
        int v = readLiteral(bits);
        int s = readBool(128);
        return s ? -v : v;
    }

    int readTree(const(byte)* tree, const(ubyte)* probs) {
        int i = 0;
        while (true) {
            int bit = readBool(probs[i >> 1]);
            int next = tree[i + bit];
            if (next <= 0) return -next;
            i = next;
        }
    }
}

struct BoolEncoder {
@nogc nothrow:
    ubyte* buf;
    size_t buf_cap;
    size_t pos;
    uint lowvalue;
    uint range;
    int count;

    void init(ubyte* out_buf, size_t cap) {
        buf = out_buf;
        buf_cap = cap;
        pos = 0;
        lowvalue = 0;
        range = 255;
        count = -24;
    }

    void writeBool(ubyte prob, int bit) {
        uint split = 1 + (((range - 1) * cast(uint)prob) >> 8);
        if (bit != 0) {
            lowvalue += split;
            range -= split;
        } else {
            range = split;
        }

        int shift = 0;
        uint r = range;
        while (r < 128) {
            r <<= 1;
            shift++;
        }
        range = r;
        count += shift;

        if (count >= 0) {
            int offset = shift - count;
            if ((lowvalue << (offset - 1)) & 0x80000000u) {
                size_t x = pos;
                while (x > 0 && buf[x - 1] == 255) {
                    buf[x - 1] = 0;
                    x--;
                }
                if (x > 0) buf[x - 1]++;
            }
            if (pos < buf_cap) {
                buf[pos++] = cast(ubyte)((lowvalue >> (24 - offset)) & 0xFFu);
            }
            lowvalue <<= offset;
            shift = count;
            lowvalue &= 0xFFFFFFu;
            count -= 8;
        }
        lowvalue <<= shift;
    }

    void writeLiteral(int val, int bits) {
        for (int i = bits - 1; i >= 0; i--) {
            writeBool(128, (val >> i) & 1);
        }
    }

    void writeSigned(int val, int bits) {
        int abs_v = val < 0 ? -val : val;
        writeLiteral(abs_v, bits);
        writeBool(128, val < 0 ? 1 : 0);
    }

    void writeTree(const(byte)* tree, const(ubyte)* probs, int sym) {
        // Walk tree via small path trace
        int[16] bits = 0;
        int[16] prob_idx = 0;
        int depth = 0;
        if (!findTreePath(tree, 0, sym, bits, prob_idx, depth)) return;
        for (int d = depth - 1; d >= 0; d--) {
            writeBool(probs[prob_idx[d]], bits[d]);
        }
    }

    size_t finish() {
        for (int i = 0; i < 32; i++) {
            writeBool(128, 0);
        }
        return pos;
    }
}

private bool findTreePath(const(byte)* tree, int node, int target,
                          ref int[16] bits, ref int[16] pidx, ref int depth) {
    for (int b = 0; b < 2; b++) {
        int nxt = tree[node + b];
        if (nxt <= 0) {
            if (-nxt == target) {
                bits[depth] = b;
                pidx[depth] = node >> 1;
                depth++;
                return true;
            }
        } else {
            if (findTreePath(tree, nxt, target, bits, pidx, depth)) {
                bits[depth] = b;
                pidx[depth] = node >> 1;
                depth++;
                return true;
            }
        }
    }
    return false;
}

// RFC 6386 Section 13.2 Coefficient Token Tree & Zigzag Scan
enum int DCT_EOB   = 0;
enum int DCT_0     = 1;
enum int DCT_1     = 2;
enum int DCT_2     = 3;
enum int DCT_3     = 4;
enum int DCT_4     = 5;
enum int DCT_CAT1  = 6;
enum int DCT_CAT2  = 7;
enum int DCT_CAT3  = 8;
enum int DCT_CAT4  = 9;
enum int DCT_CAT5  = 10;
enum int DCT_CAT6  = 11;

immutable byte[22] VP8_COEF_TREE = [
    -DCT_EOB, 2,
    -DCT_0, 4,
    -DCT_1, 6,
    8, 12,
    -DCT_2, 10,
    -DCT_3, -DCT_4,
    14, 16,
    -DCT_CAT1, -DCT_CAT2,
    18, 20,
    -DCT_CAT3, -DCT_CAT4,
    -DCT_CAT5, -DCT_CAT6
];

// RFC 6386 Keyframe Y16x16 intra mode tree (DC, V, H, TM, B_PRED=4)
immutable byte[8] VP8_KF_YMODE_TREE = [
    -4, 2,    // B_PRED=4 vs inner
    -0, 4,    // DC=0 vs inner
    -1, 6,    // V=1 vs inner
    -2, -3    // H=2 vs TM=3
];
immutable ubyte[4] VP8_KF_YMODE_PROBS = [145, 156, 163, 128];

// Chroma UV intra mode tree (DC, V, H, TM)
immutable byte[6] VP8_UV_MODE_TREE = [
    -0, 2,
    -1, 4,
    -2, -3
];
immutable ubyte[3] VP8_KF_UV_MODE_PROBS = [142, 114, 183];

immutable ubyte[16] VP8_ZIGZAG = [
    0, 1, 4, 8,
    5, 2, 3, 6,
    9, 12, 13, 10,
    7, 11, 14, 15
];

immutable ubyte[8] VP8_COEF_BANDS = [
    0, 1, 2, 3, 6, 4, 5, 6
];

// Extra bit probabilities for CAT1..CAT6 (RFC 6386 Section 13.2)
immutable ubyte[12] CAT_PROBS_1 = [159, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
immutable ubyte[12] CAT_PROBS_2 = [165, 145, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
immutable ubyte[12] CAT_PROBS_3 = [173, 148, 140, 0, 0, 0, 0, 0, 0, 0, 0, 0];
immutable ubyte[12] CAT_PROBS_4 = [176, 155, 140, 135, 0, 0, 0, 0, 0, 0, 0, 0];
immutable ubyte[12] CAT_PROBS_5 = [180, 157, 141, 134, 130, 0, 0, 0, 0, 0, 0, 0];
immutable ubyte[12] CAT_PROBS_6 = [254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129, 0];

// Probability context array [plane_type: 4][band: 8][prev_ctx: 3][node: 11]
struct CoefProbs {
    ubyte[11][3][8][4] p;
}

void initDefaultCoefProbs(CoefProbs* cp) {
    // Initialize deterministic RFC 6386-style probability tables across plane/band/context
    static immutable ubyte[11] base0 = [128, 128, 142, 168, 188, 192, 210, 224, 236, 244, 250];
    static immutable ubyte[11] base1 = [196, 160, 178, 184, 198, 206, 220, 230, 240, 246, 252];
    static immutable ubyte[11] base2 = [232, 198, 196, 204, 212, 218, 228, 236, 244, 248, 253];
    for (int t = 0; t < 4; t++) {
        for (int b = 0; b < 8; b++) {
            for (int c = 0; c < 3; c++) {
                const(ubyte)* src = (c == 0) ? base0.ptr : ((c == 1) ? base1.ptr : base2.ptr);
                for (int n = 0; n < 11; n++) {
                    int v = cast(int)src[n] + (b * 2) - (t * 3);
                    if (v < 8) v = 8;
                    if (v > 253) v = 253;
                    cp.p[t][b][c][n] = cast(ubyte)v;
                }
            }
        }
    }
}

private int coefBandForPos(int pos) {
    if (pos == 0) return 0;
    if (pos == 1) return 1;
    if (pos == 2 || pos == 3) return 2;
    if (pos >= 4 && pos <= 6) return 3;
    if (pos >= 7 && pos <= 10) return 4;
    if (pos >= 11 && pos <= 13) return 5;
    return 6;
}

private int readCatExtra(BoolDecoder* bd, int cat) {
    const(ubyte)* cp = CAT_PROBS_1.ptr;
    int base = 5;
    int nbits = 1;
    if (cat == DCT_CAT2) { cp = CAT_PROBS_2.ptr; base = 7; nbits = 2; }
    else if (cat == DCT_CAT3) { cp = CAT_PROBS_3.ptr; base = 11; nbits = 3; }
    else if (cat == DCT_CAT4) { cp = CAT_PROBS_4.ptr; base = 19; nbits = 4; }
    else if (cat == DCT_CAT5) { cp = CAT_PROBS_5.ptr; base = 35; nbits = 5; }
    else if (cat == DCT_CAT6) { cp = CAT_PROBS_6.ptr; base = 67; nbits = 11; }

    int v = 0;
    for (int i = 0; i < nbits; i++) {
        v = (v << 1) | bd.readBool(cp[i]);
    }
    return base + v;
}

private void writeCatExtra(BoolEncoder* be, int cat, int mag) {
    const(ubyte)* cp = CAT_PROBS_1.ptr;
    int base = 5;
    int nbits = 1;
    if (cat == DCT_CAT2) { cp = CAT_PROBS_2.ptr; base = 7; nbits = 2; }
    else if (cat == DCT_CAT3) { cp = CAT_PROBS_3.ptr; base = 11; nbits = 3; }
    else if (cat == DCT_CAT4) { cp = CAT_PROBS_4.ptr; base = 19; nbits = 4; }
    else if (cat == DCT_CAT5) { cp = CAT_PROBS_5.ptr; base = 35; nbits = 5; }
    else if (cat == DCT_CAT6) { cp = CAT_PROBS_6.ptr; base = 67; nbits = 11; }

    int rem = mag - base;
    for (int i = nbits - 1; i >= 0; i--) {
        be.writeBool(cp[i], (rem >> i) & 1);
    }
}

void encodeBlockTokens(BoolEncoder* be, const(CoefProbs)* cp, int plane_type,
                       int start_pos, int prev_ctx, const(short)* qcoeffs) {
    int last_nz = -1;
    for (int i = 15; i >= start_pos; i--) {
        if (qcoeffs[VP8_ZIGZAG[i]] != 0) { last_nz = i; break; }
    }
    int ctx = prev_ctx;
    int skip_eob = 0;
    for (int i = start_pos; i <= last_nz; i++) {
        int band = coefBandForPos(i);
        const(ubyte)* probs = cp.p[plane_type][band][ctx].ptr;
        short v = qcoeffs[VP8_ZIGZAG[i]];
        int mag = v < 0 ? -v : v;
        if (mag == 0) {
            // Skip node 0 (EOB) if previous was DCT_0
            if (skip_eob) {
                // write from node 2
                be.writeBool(probs[1], 0);
            } else {
                be.writeBool(probs[0], 1);
                be.writeBool(probs[1], 0);
            }
            ctx = 0;
            skip_eob = 1;
        } else {
            int tok = DCT_CAT6;
            if (mag == 1) tok = DCT_1;
            else if (mag == 2) tok = DCT_2;
            else if (mag == 3) tok = DCT_3;
            else if (mag == 4) tok = DCT_4;
            else if (mag <= 6) tok = DCT_CAT1;
            else if (mag <= 10) tok = DCT_CAT2;
            else if (mag <= 18) tok = DCT_CAT3;
            else if (mag <= 34) tok = DCT_CAT4;
            else if (mag <= 66) tok = DCT_CAT5;

            if (skip_eob) {
                // Encode in subtree starting at node 2
                int[16] bits = 0;
                int[16] pidx = 0;
                int depth = 0;
                if (findTreePath(VP8_COEF_TREE.ptr, 2, tok, bits, pidx, depth)) {
                    for (int d = depth - 1; d >= 0; d--) {
                        be.writeBool(probs[pidx[d]], bits[d]);
                    }
                }
            } else {
                be.writeTree(VP8_COEF_TREE.ptr, probs, tok);
            }
            if (tok >= DCT_CAT1) writeCatExtra(be, tok, mag);
            be.writeBool(128, v < 0 ? 1 : 0);
            ctx = (mag == 1) ? 1 : 2;
            skip_eob = 0;
        }
    }
    if (last_nz < 15) {
        int band = coefBandForPos(last_nz + 1);
        const(ubyte)* probs = cp.p[plane_type][band][ctx].ptr;
        be.writeBool(probs[0], 0); // EOB
    }
}

int decodeBlockTokens(BoolDecoder* bd, const(CoefProbs)* cp, int plane_type,
                      int start_pos, int prev_ctx, short* coeffs_out, short dc_quant, short ac_quant) {
    for (int i = 0; i < 16; i++) coeffs_out[i] = 0;
    int ctx = prev_ctx;
    int skip_eob = 0;
    int nz_count = 0;

    for (int i = start_pos; i < 16; i++) {
        int band = coefBandForPos(i);
        const(ubyte)* probs = cp.p[plane_type][band][ctx].ptr;
        int tok;
        if (skip_eob) {
            // Start at node 2
            int node = 2;
            while (true) {
                int bit = bd.readBool(probs[node >> 1]);
                int next = VP8_COEF_TREE[node + bit];
                if (next <= 0) { tok = -next; break; }
                node = next;
            }
        } else {
            tok = bd.readTree(VP8_COEF_TREE.ptr, probs);
        }

        if (tok == DCT_EOB) break;
        if (tok == DCT_0) {
            ctx = 0;
            skip_eob = 1;
            continue;
        }

        int mag;
        if (tok <= DCT_4) {
            mag = tok - DCT_0; // 1..4
        } else {
            mag = readCatExtra(bd, tok);
        }
        int sign = bd.readBool(128);
        int val = sign ? -mag : mag;
        int zz = VP8_ZIGZAG[i];
        short q = (zz == 0) ? dc_quant : ac_quant;
        coeffs_out[zz] = cast(short)(val * q);
        nz_count++;
        ctx = (mag == 1) ? 1 : 2;
        skip_eob = 0;
    }
    return nz_count > 0 ? 1 : 0;
}
