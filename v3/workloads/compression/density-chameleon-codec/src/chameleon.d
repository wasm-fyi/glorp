module chameleon;

extern(C) {
    void dict_reset();
    int dict_probe_and_update(uint h, uint word);
    uint dict_lookup(uint h);
    void dict_store(uint h, uint word);
}

pragma(inline, true)
uint chameleonHash(uint w) {
    return (w * 2654435761u) >> 16;
}

pragma(inline, true)
uint readU32LE(const(ubyte)* p) {
    return cast(uint)p[0]
        | (cast(uint)p[1] << 8)
        | (cast(uint)p[2] << 16)
        | (cast(uint)p[3] << 24);
}

pragma(inline, true)
void writeU32LE(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v & 0xFFu);
    p[1] = cast(ubyte)((v >> 8) & 0xFFu);
    p[2] = cast(ubyte)((v >> 16) & 0xFFu);
    p[3] = cast(ubyte)((v >> 24) & 0xFFu);
}

pragma(inline, true)
ushort readU16LE(const(ubyte)* p) {
    return cast(ushort)(cast(uint)p[0] | (cast(uint)p[1] << 8));
}

pragma(inline, true)
void writeU16LE(ubyte* p, ushort v) {
    p[0] = cast(ubyte)(v & 0xFFu);
    p[1] = cast(ubyte)((v >> 8) & 0xFFu);
}

struct ChameleonStats {
    size_t out_bytes;
    ulong dict_hits;
    ulong dict_misses;
}

ChameleonStats chameleonCompress(const(ubyte)* src, size_t src_len, ubyte* dst) {
    ChameleonStats st;
    dict_reset();

    // Header: 4-byte uncompressed length
    writeU32LE(dst, cast(uint)src_len);
    size_t in_pos = 0;
    size_t out_pos = 4;

    const size_t full_words = src_len / 4;
    size_t words_done = 0;

    while (words_done < full_words) {
        size_t group_words = full_words - words_done;
        if (group_words > 32) group_words = 32;

        size_t sig_pos = out_pos;
        out_pos += 4;
        uint sig = 0;

        for (size_t b = 0; b < group_words; b++) {
            uint w = readU32LE(src + in_pos);
            in_pos += 4;
            uint h = chameleonHash(w);
            if (dict_probe_and_update(h, w) != 0) {
                sig |= (1u << b);
                writeU16LE(dst + out_pos, cast(ushort)h);
                out_pos += 2;
                st.dict_hits++;
            } else {
                writeU32LE(dst + out_pos, w);
                out_pos += 4;
                st.dict_misses++;
            }
        }
        writeU32LE(dst + sig_pos, sig);
        words_done += group_words;
    }

    // Copy any 0..3 trailing residual bytes
    while (in_pos < src_len) {
        dst[out_pos++] = src[in_pos++];
    }

    st.out_bytes = out_pos;
    return st;
}

bool chameleonDecompress(const(ubyte)* src, size_t comp_len, ubyte* dst, size_t dst_cap, size_t* out_len) {
    if (comp_len < 4) return false;
    dict_reset();

    uint raw_len = readU32LE(src);
    if (raw_len > dst_cap) return false;

    size_t in_pos = 4;
    size_t out_pos = 0;
    const size_t full_words = raw_len / 4;
    size_t words_done = 0;

    while (words_done < full_words) {
        if (in_pos + 4 > comp_len) return false;
        uint sig = readU32LE(src + in_pos);
        in_pos += 4;

        size_t group_words = full_words - words_done;
        if (group_words > 32) group_words = 32;

        for (size_t b = 0; b < group_words; b++) {
            uint w;
            if ((sig & (1u << b)) != 0) {
                if (in_pos + 2 > comp_len) return false;
                uint h = readU16LE(src + in_pos);
                in_pos += 2;
                w = dict_lookup(h);
            } else {
                if (in_pos + 4 > comp_len) return false;
                w = readU32LE(src + in_pos);
                in_pos += 4;
                dict_store(chameleonHash(w), w);
            }
            writeU32LE(dst + out_pos, w);
            out_pos += 4;
        }
        words_done += group_words;
    }

    while (out_pos < raw_len) {
        if (in_pos >= comp_len) return false;
        dst[out_pos++] = src[in_pos++];
    }

    *out_len = out_pos;
    return in_pos == comp_len;
}
