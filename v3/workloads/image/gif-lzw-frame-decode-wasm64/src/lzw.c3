module lzw;

const uint MAX_LZW_CODES = 4096;

struct LzwDecoder {
    ushort[MAX_LZW_CODES] prefix;
    char[MAX_LZW_CODES] suffix;
    char[MAX_LZW_CODES] first_char;
    char[MAX_LZW_CODES] stack;
    uint clear_resets;
}

struct SubblockReader {
    char* data;
    uint len;
    uint pos;
    uint block_rem;
    uint bit_buf;
    uint bit_cnt;
    bool eof;
}

fn void reader_init(SubblockReader* r, char* data, uint len, uint start_pos) {
    r.data = data;
    r.len = len;
    r.pos = start_pos;
    r.block_rem = 0;
    r.bit_buf = 0;
    r.bit_cnt = 0;
    r.eof = false;
}

fn int reader_next_byte(SubblockReader* r) {
    if (r.eof) return -1;
    while (r.block_rem == 0) {
        if (r.pos >= r.len) {
            r.eof = true;
            return -1;
        }
        uint blen = (uint)r.data[r.pos++];
        if (blen == 0) {
            r.eof = true;
            return -1;
        }
        if (r.pos + blen > r.len) {
            r.eof = true;
            return -1;
        }
        r.block_rem = blen;
    }
    r.block_rem--;
    return (int)(uint)r.data[r.pos++];
}

fn int reader_read_bits(SubblockReader* r, uint nbits) {
    while (r.bit_cnt < nbits) {
        int b = reader_next_byte(r);
        if (b < 0) return -1;
        r.bit_buf |= ((uint)b) << r.bit_cnt;
        r.bit_cnt += 8;
    }
    uint code = r.bit_buf & ((1u << nbits) - 1u);
    r.bit_buf >>= nbits;
    r.bit_cnt -= nbits;
    return (int)code;
}

fn void reader_skip_rest(SubblockReader* r) {
    if (r.eof) return;
    r.pos += r.block_rem;
    r.block_rem = 0;
    while (r.pos < r.len) {
        uint blen = (uint)r.data[r.pos++];
        if (blen == 0) break;
        if (r.pos + blen > r.len) {
            r.pos = r.len;
            break;
        }
        r.pos += blen;
    }
    r.eof = true;
}

// Decodes GIF LZW sub-blocks into `out_idx[0..out_cap-1]`.
// Returns decoded pixel count, or -1 on error. Updates `*end_pos`.
fn int decode_subblocks(
    LzwDecoder* dec,
    char* src,
    uint src_len,
    uint start_pos,
    uint min_code_size,
    char* out_idx,
    uint out_cap,
    uint* end_pos
) {
    if (min_code_size < 2 || min_code_size > 8) return -1;

    SubblockReader r;
    reader_init(&r, src, src_len, start_pos);

    uint clear_code = 1u << min_code_size;
    uint eoi_code = clear_code + 1u;
    uint next_code = clear_code + 2u;
    uint code_size = min_code_size + 1u;
    uint code_limit = 1u << code_size;
    dec.clear_resets = 0;

    for (uint i = 0; i < clear_code; i++) {
        dec.prefix[i] = 0;
        dec.suffix[i] = (char)i;
        dec.first_char[i] = (char)i;
    }

    uint out_pos = 0;
    int old_code = -1;

    while (true) {
        int c_raw = reader_read_bits(&r, code_size);
        if (c_raw < 0) break;
        uint code = (uint)c_raw;

        if (code == clear_code) {
            dec.clear_resets++;
            code_size = min_code_size + 1u;
            code_limit = 1u << code_size;
            next_code = clear_code + 2u;
            old_code = -1;
            continue;
        }
        if (code == eoi_code) {
            break;
        }

        if (old_code < 0) {
            if (code >= clear_code) return -1;
            if (out_pos < out_cap) {
                out_idx[out_pos++] = (char)code;
            }
            old_code = (int)code;
            continue;
        }

        uint cur = code;
        uint sp = 0;

        if (code == next_code) {
            dec.stack[sp++] = dec.first_char[(uint)old_code];
            cur = (uint)old_code;
        } else if (code > next_code) {
            return -1;
        }

        while (cur >= clear_code) {
            if (sp >= MAX_LZW_CODES) return -1;
            dec.stack[sp++] = dec.suffix[cur];
            cur = (uint)dec.prefix[cur];
        }
        char first = dec.first_char[cur];
        dec.stack[sp++] = first;

        while (sp > 0) {
            sp--;
            if (out_pos < out_cap) {
                out_idx[out_pos++] = dec.stack[sp];
            }
        }

        if (next_code < MAX_LZW_CODES) {
            dec.prefix[next_code] = (ushort)old_code;
            dec.suffix[next_code] = first;
            dec.first_char[next_code] = dec.first_char[(uint)old_code];
            next_code++;
            if (next_code == code_limit && code_size < 12u) {
                code_size++;
                code_limit = 1u << code_size;
            }
        }
        old_code = (int)code;
    }

    reader_skip_rest(&r);
    *end_pos = r.pos;
    return (int)out_pos;
}
