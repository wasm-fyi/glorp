module encoder;

const uint HASH_SIZE = 8192;

struct LzwEncoder {
    uint[HASH_SIZE] keys;
    ushort[HASH_SIZE] vals;
    char[255] subblock;
    uint sub_len;
    uint bit_buf;
    uint bit_cnt;
    char* dst;
    uint pos;
    uint cap;
}

fn void enc_flush_subblock(LzwEncoder* e) {
    if (e.sub_len == 0) return;
    if (e.pos + 1u + e.sub_len <= e.cap) {
        e.dst[e.pos++] = (char)e.sub_len;
        for (uint i = 0; i < e.sub_len; i++) {
            e.dst[e.pos++] = e.subblock[i];
        }
    }
    e.sub_len = 0;
}

fn void enc_emit_byte(LzwEncoder* e, char b) {
    e.subblock[e.sub_len++] = b;
    if (e.sub_len == 255u) {
        enc_flush_subblock(e);
    }
}

fn void enc_write_bits(LzwEncoder* e, uint code, uint nbits) {
    e.bit_buf |= code << e.bit_cnt;
    e.bit_cnt += nbits;
    while (e.bit_cnt >= 8u) {
        enc_emit_byte(e, (char)(e.bit_buf & 0xFFu));
        e.bit_buf >>= 8u;
        e.bit_cnt -= 8u;
    }
}

fn void enc_clear_hash(LzwEncoder* e) {
    for (uint i = 0; i < HASH_SIZE; i++) {
        e.keys[i] = 0xFFFFFFFFu;
    }
}

fn int enc_find(LzwEncoder* e, uint prefix, char sym) {
    uint key = (prefix << 8u) | (uint)sym;
    uint h = ((key * 2654435761u) >> 19u) & (HASH_SIZE - 1u);
    while (e.keys[h] != 0xFFFFFFFFu) {
        if (e.keys[h] == key) return (int)e.vals[h];
        h = (h + 1u) & (HASH_SIZE - 1u);
    }
    return -1;
}

fn void enc_insert(LzwEncoder* e, uint prefix, char sym, ushort code) {
    uint key = (prefix << 8u) | (uint)sym;
    uint h = ((key * 2654435761u) >> 19u) & (HASH_SIZE - 1u);
    while (e.keys[h] != 0xFFFFFFFFu) {
        h = (h + 1u) & (HASH_SIZE - 1u);
    }
    e.keys[h] = key;
    e.vals[h] = code;
}

fn uint encode_lzw_subblocks(LzwEncoder* e, char* pixels, uint count, uint min_code_size, char* dst, uint cap) {
    e.dst = dst;
    e.pos = 0;
    e.cap = cap;
    e.sub_len = 0;
    e.bit_buf = 0;
    e.bit_cnt = 0;

    uint clear_code = 1u << min_code_size;
    uint eoi_code = clear_code + 1u;
    uint next_code = clear_code + 2u;
    uint code_size = min_code_size + 1u;
    uint code_limit = 1u << code_size;

    enc_clear_hash(e);
    enc_write_bits(e, clear_code, code_size);

    if (count == 0) {
        enc_write_bits(e, eoi_code, code_size);
        if (e.bit_cnt > 0u) enc_emit_byte(e, (char)(e.bit_buf & 0xFFu));
        enc_flush_subblock(e);
        if (e.pos < e.cap) e.dst[e.pos++] = 0;
        return e.pos;
    }

    uint cur = (uint)pixels[0];
    for (uint i = 1; i < count; i++) {
        char sym = pixels[i];
        int found = enc_find(e, cur, sym);
        if (found >= 0) {
            cur = (uint)found;
        } else {
            enc_write_bits(e, cur, code_size);
            if (next_code < 4096u) {
                enc_insert(e, cur, sym, (ushort)next_code);
                if (next_code == code_limit && code_size < 12u) {
                    code_size++;
                    code_limit = 1u << code_size;
                }
                next_code++;
            } else {
                // Emit clear code and reset dictionary on 4096-entry saturation
                enc_write_bits(e, clear_code, code_size);
                enc_clear_hash(e);
                code_size = min_code_size + 1u;
                code_limit = 1u << code_size;
                next_code = clear_code + 2u;
            }
            cur = (uint)sym;
        }
    }

    enc_write_bits(e, cur, code_size);
    enc_write_bits(e, eoi_code, code_size);
    if (e.bit_cnt > 0u) {
        enc_emit_byte(e, (char)(e.bit_buf & 0xFFu));
    }
    enc_flush_subblock(e);
    if (e.pos < e.cap) {
        e.dst[e.pos++] = 0; // block terminator
    }
    return e.pos;
}

fn void write_u16_le(char* buf, uint* pos, ushort v) {
    buf[*pos] = (char)(v & 0xFFu);
    buf[*pos + 1u] = (char)((v >> 8u) & 0xFFu);
    *pos += 2u;
}

fn uint build_animated_gif(
    LzwEncoder* enc,
    char* out_buf,
    uint out_cap,
    uint w,
    uint h,
    uint nframes,
    uint seed
) {
    uint pos = 0;
    // "GIF89a"
    out_buf[pos++] = 'G'; out_buf[pos++] = 'I'; out_buf[pos++] = 'F';
    out_buf[pos++] = '8'; out_buf[pos++] = '9'; out_buf[pos++] = 'a';
    write_u16_le(out_buf, &pos, (ushort)w);
    write_u16_le(out_buf, &pos, (ushort)h);
    out_buf[pos++] = (char)0xF4; // GCT present (1), 5-bit color res, 32 colors (size code 4 -> 2^5=32)
    out_buf[pos++] = 0;          // bg_index = 0
    out_buf[pos++] = 0;          // pixel aspect ratio

    // 32-entry Global Color Table
    for (uint i = 0; i < 32u; i++) {
        out_buf[pos++] = (char)((i * 37u + seed * 13u) & 0xFFu);
        out_buf[pos++] = (char)((i * 73u + seed * 29u) & 0xFFu);
        out_buf[pos++] = (char)((i * 19u + seed * 53u) & 0xFFu);
    }

    // Netscape 2.0 Application Extension
    char[19] netscape = {
        0x21, 0xFF, 0x0B,
        'N','E','T','S','C','A','P','E','2','.','0',
        0x03, 0x01, 0x00, 0x00, 0x00
    };
    for (uint i = 0; i < 19u; i++) out_buf[pos++] = netscape[i];

    char[4096] idx_tmp;
    char[4096] inter_tmp;

    for (uint f = 0; f < nframes; f++) {
        uint disposal = (f % 3u) + 1u; // exercise disposal 1, 2, 3
        bool use_trans = (f & 1u) != 0;
        bool use_lct = (f == 2u);
        bool interlaced = (f == 1u || f == 3u);

        uint fx = (f == 0) ? 0u : (f * 4u) % (w / 2u);
        uint fy = (f == 0) ? 0u : (f * 3u) % (h / 2u);
        uint fw = w - fx;
        uint fh = h - fy;

        // Graphic Control Extension
        out_buf[pos++] = 0x21;
        out_buf[pos++] = 0xF9;
        out_buf[pos++] = 0x04;
        out_buf[pos++] = (char)((disposal << 2u) | (use_trans ? 1u : 0u));
        write_u16_le(out_buf, &pos, 10);
        out_buf[pos++] = 0; // transparent index = 0
        out_buf[pos++] = 0;

        // Image Descriptor
        out_buf[pos++] = 0x2C;
        write_u16_le(out_buf, &pos, (ushort)fx);
        write_u16_le(out_buf, &pos, (ushort)fy);
        write_u16_le(out_buf, &pos, (ushort)fw);
        write_u16_le(out_buf, &pos, (ushort)fh);
        out_buf[pos++] = (char)((use_lct ? 0x80u : 0u) | (interlaced ? 0x40u : 0u) | (use_lct ? 4u : 0u));

        if (use_lct) {
            for (uint i = 0; i < 32u; i++) {
                out_buf[pos++] = (char)((255u - i * 7u + seed) & 0xFFu);
                out_buf[pos++] = (char)((i * 41u + f * 17u) & 0xFFu);
                out_buf[pos++] = (char)((i * 89u + 11u) & 0xFFu);
            }
        }

        // Synthesize sprite frame pattern (varied enough to trigger 9..12-bit growth & clear resets)
        uint rng = (seed * 1664525u + f * 1013904223u) | 1u;
        for (uint y = 0; y < fh; y++) {
            for (uint x = 0; x < fw; x++) {
                rng ^= rng << 13u;
                rng ^= rng >> 17u;
                rng ^= rng << 5u;
                uint val = ((x + y * 3u + f * 5u) ^ (rng & 7u)) & 31u;
                if (use_trans && ((x + y) & 7u) == 0u) {
                    val = 0u;
                }
                idx_tmp[y * fw + x] = (char)val;
            }
        }

        char* lzw_src = &idx_tmp[0];
        if (interlaced) {
            uint[4] pass_start = { 0, 4, 2, 1 };
            uint[4] pass_step = { 8, 8, 4, 2 };
            uint dst_row = 0;
            for (uint p = 0; p < 4u; p++) {
                for (uint y = pass_start[p]; y < fh; y += pass_step[p]) {
                    for (uint x = 0; x < fw; x++) {
                        inter_tmp[dst_row * fw + x] = idx_tmp[y * fw + x];
                    }
                    dst_row++;
                }
            }
            lzw_src = &inter_tmp[0];
        }

        uint min_code_size = 5;
        out_buf[pos++] = (char)min_code_size;
        uint lzw_bytes = encode_lzw_subblocks(enc, lzw_src, fw * fh, min_code_size, &out_buf[pos], out_cap - pos);
        pos += lzw_bytes;
    }

    out_buf[pos++] = 0x3B; // Trailer
    return pos;
}
