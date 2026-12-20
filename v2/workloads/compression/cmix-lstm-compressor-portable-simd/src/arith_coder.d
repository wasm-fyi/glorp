module arith_coder;

@nogc nothrow:

/* High-precision 32-bit binary arithmetic coder (CMIX / PAQ8 style interval coding)
   using 12-bit calibrated probabilities p in [1..4095] representing P(bit=1) = p/4096. */

struct ArithEncoder {
@nogc nothrow:
    uint low;
    uint high;
    ubyte* out_buf;
    size_t out_pos;
    size_t out_cap;

    void reset(ubyte* buf, size_t cap) {
        low = 0u;
        high = 0xFFFFFFFFu;
        out_buf = buf;
        out_pos = 0;
        out_cap = cap;
    }

    pragma(inline, true)
    void encodeBit(int bit, int prob12) {
        if (prob12 < 1) prob12 = 1;
        if (prob12 > 4095) prob12 = 4095;
        /* Subdivide [low, high] using 64-bit multiplication to avoid any truncation bias */
        ulong range = cast(ulong)(high - low) + 1UL;
        uint mid = low + cast(uint)((range * cast(ulong)prob12) >> 12);
        if (mid == low) mid = low + 1u;
        if (mid >= high) mid = high;

        /* Bit 1 occupies [low, mid - 1]; Bit 0 occupies [mid, high] */
        if (bit != 0) {
            high = mid - 1u;
        } else {
            low = mid;
        }

        /* Emit matching leading bytes */
        while (((low ^ high) & 0xFF000000u) == 0u) {
            if (out_pos < out_cap) {
                out_buf[out_pos++] = cast(ubyte)(high >> 24);
            }
            low <<= 8;
            high = (high << 8) | 0xFFu;
        }
    }

    size_t finish() {
        for (int i = 0; i < 4; i++) {
            if (out_pos < out_cap) {
                out_buf[out_pos++] = cast(ubyte)(high >> 24);
            }
            high <<= 8;
        }
        return out_pos;
    }
}

struct ArithDecoder {
@nogc nothrow:
    uint low;
    uint high;
    uint code;
    const(ubyte)* in_buf;
    size_t in_pos;
    size_t in_len;

    void reset(const(ubyte)* buf, size_t len) {
        low = 0u;
        high = 0xFFFFFFFFu;
        code = 0u;
        in_buf = buf;
        in_pos = 0;
        in_len = len;
        for (int i = 0; i < 4; i++) {
            code = (code << 8) | readByte();
        }
    }

    private pragma(inline, true)
    uint readByte() {
        if (in_pos < in_len) {
            return cast(uint)in_buf[in_pos++];
        }
        return 0u;
    }

    pragma(inline, true)
    int decodeBit(int prob12) {
        if (prob12 < 1) prob12 = 1;
        if (prob12 > 4095) prob12 = 4095;
        ulong range = cast(ulong)(high - low) + 1UL;
        uint mid = low + cast(uint)((range * cast(ulong)prob12) >> 12);
        if (mid == low) mid = low + 1u;
        if (mid >= high) mid = high;

        int bit;
        if (code < mid) {
            bit = 1;
            high = mid - 1u;
        } else {
            bit = 0;
            low = mid;
        }

        while (((low ^ high) & 0xFF000000u) == 0u) {
            low <<= 8;
            high = (high << 8) | 0xFFu;
            code = (code << 8) | readByte();
        }
        return bit;
    }
}
