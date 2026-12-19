module delta_codec;

extern(C) {
    ulong simd_compute_dod_and_score(const long* ts, long* dod_out, size_t n);
    void* glorp_malloc(size_t size);
    void glorp_free(void* ptr);
}

pragma(inline, true)
ulong zigzagEncode64(long v) {
    return (cast(ulong)v << 1) ^ cast(ulong)(v >> 63);
}

pragma(inline, true)
long zigzagDecode64(ulong u) {
    return cast(long)((u >> 1) ^ (~(u & 1UL) + 1UL));
}

size_t writeVarint64(ubyte* dst, size_t pos, ulong val) {
    while (val >= 0x80UL) {
        dst[pos++] = cast(ubyte)((val & 0x7FUL) | 0x80UL);
        val >>= 7;
    }
    dst[pos++] = cast(ubyte)val;
    return pos;
}

size_t readVarint64(const(ubyte)* src, size_t pos, ulong* out_val) {
    ulong result = 0;
    uint shift = 0;
    while (true) {
        ubyte b = src[pos++];
        result |= cast(ulong)(b & 0x7F) << shift;
        if ((b & 0x80) == 0) break;
        shift += 7;
    }
    *out_val = result;
    return pos;
}

struct EncodeResult {
    size_t compressed_bytes;
    ulong small_dod_score;
}

EncodeResult encodeDeltaDeltaZigZag(const(long)* ts, size_t n, ubyte* out_buf) {
    EncodeResult res;
    if (n == 0) return res;

    long* dod = cast(long*)glorp_malloc(n * long.sizeof);
    res.small_dod_score = simd_compute_dod_and_score(ts, dod, n);

    size_t pos = 0;
    // First timestamp stored ZigZag-encoded directly, followed by delta-of-deltas
    for (size_t i = 0; i < n; i++) {
        ulong zz = zigzagEncode64(dod[i]);
        pos = writeVarint64(out_buf, pos, zz);
    }

    glorp_free(dod);
    res.compressed_bytes = pos;
    return res;
}

bool decodeDeltaDeltaZigZag(const(ubyte)* src, size_t comp_bytes, size_t n, long* out_ts) {
    if (n == 0) return true;
    size_t pos = 0;

    ulong zz0 = 0;
    pos = readVarint64(src, pos, &zz0);
    out_ts[0] = zigzagDecode64(zz0);
    if (n == 1) return pos == comp_bytes;

    ulong zz1 = 0;
    pos = readVarint64(src, pos, &zz1);
    long d1 = zigzagDecode64(zz1);
    out_ts[1] = out_ts[0] + d1;

    for (size_t i = 2; i < n; i++) {
        ulong zz = 0;
        pos = readVarint64(src, pos, &zz);
        long d2 = zigzagDecode64(zz);
        d1 += d2;
        out_ts[i] = out_ts[i - 1] + d1;
    }
    return pos == comp_bytes;
}
