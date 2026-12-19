module hpack;

import huffman;
import hpack_table;

const usz INVALID_HPACK = 0xFFFFFFFF;

struct HeaderField {
    char* name;
    usz name_len;
    char* val;
    usz val_len;
    bool never_index;
}

alias HeaderCheckFn = fn long(HeaderField* hf);

// Sign-extending delta helper exercising Wasm 2.0 sign-extension opcodes.
fn long sign_extend_header_bias(short bias) @noinline {
    return (long)bias;
}

fn long check_pseudo_header(HeaderField* hf) {
    short b = (hf.name_len > 0 && hf.name[0] == ':') ? (short)-17 : (short)31;
    return sign_extend_header_bias(b) + (long)hf.val_len;
}

fn long check_sensitive_header(HeaderField* hf) {
    short b = hf.never_index ? (short)-64 : (short)19;
    return sign_extend_header_bias(b) + (long)hf.name_len;
}

fn usz encode_int(usz val, uint prefix_bits, char prefix_mask, char* dst, usz cap) {
    usz max_prefix = (usz)((1u << prefix_bits) - 1u);
    usz out = 0;
    if (val < max_prefix) {
        if (out >= cap) return INVALID_HPACK;
        dst[out++] = (char)(prefix_mask | (char)val);
        return out;
    }
    if (out >= cap) return INVALID_HPACK;
    dst[out++] = (char)(prefix_mask | (char)max_prefix);
    val -= max_prefix;
    while (val >= 128) {
        if (out >= cap) return INVALID_HPACK;
        dst[out++] = (char)((val & 0x7F) | 0x80);
        val >>= 7;
    }
    if (out >= cap) return INVALID_HPACK;
    dst[out++] = (char)val;
    return out;
}

fn bool decode_int(char* src, usz len, usz* off, uint prefix_bits, usz* out_val) {
    if (*off >= len) return false;
    usz mask = (usz)((1u << prefix_bits) - 1u);
    usz val = (usz)src[(*off)++] & mask;
    if (val < mask) {
        *out_val = val;
        return true;
    }
    usz m = 0;
    while (*off < len) {
        char b = src[(*off)++];
        val += (usz)(b & 0x7F) << m;
        if ((b & 0x80) == 0) {
            *out_val = val;
            return true;
        }
        m += 7;
        if (m > 28) return false;
    }
    return false;
}

fn usz encode_string(char* s, usz slen, bool try_huffman, char* dst, usz cap) {
    usz hlen = try_huffman ? huffman::encoded_len(s, slen) : slen + 1;
    if (try_huffman && hlen < slen) {
        usz ilen = encode_int(hlen, 7, 0x80, dst, cap);
        if (ilen == INVALID_HPACK || ilen + hlen > cap) return INVALID_HPACK;
        usz written = huffman::encode(s, slen, dst + ilen, cap - ilen);
        if (written != hlen) return INVALID_HPACK;
        return ilen + written;
    }
    usz ilen = encode_int(slen, 7, 0x00, dst, cap);
    if (ilen == INVALID_HPACK || ilen + slen > cap) return INVALID_HPACK;
    for (usz i = 0; i < slen; i++) dst[ilen + i] = s[i];
    return ilen + slen;
}

fn bool decode_string(
    huffman::HuffTrie* trie,
    char* src,
    usz len,
    usz* off,
    char* out_buf,
    usz out_cap,
    usz* out_len
) {
    if (*off >= len) return false;
    bool is_huff = (src[*off] & 0x80) != 0;
    usz slen = 0;
    if (!decode_int(src, len, off, 7, &slen)) return false;
    if (*off + slen > len) return false;
    if (is_huff) {
        usz dlen = huffman::decode(trie, src + *off, slen, out_buf, out_cap);
        if (dlen == huffman::INVALID_HUFF) return false;
        *out_len = dlen;
    } else {
        if (slen > out_cap) return false;
        for (usz i = 0; i < slen; i++) out_buf[i] = src[*off + i];
        *out_len = slen;
    }
    *off += slen;
    return true;
}

fn usz encode_size_update(hpack_table::DynamicTable* dt, usz new_max, char* dst, usz cap) {
    hpack_table::dyn_set_max_size(dt, new_max);
    return encode_int(new_max, 5, 0x20, dst, cap);
}

fn usz encode_header_block(
    hpack_table::DynamicTable* dt,
    HeaderField* headers,
    usz count,
    bool use_huffman,
    char* dst,
    usz cap
) {
    usz pos = 0;
    for (usz i = 0; i < count; i++) {
        HeaderField* hf = &headers[i];
        usz exact_idx = 0;
        usz name_idx = 0;
        hpack_table::find_match(dt, hf.name, hf.name_len, hf.val, hf.val_len, &exact_idx, &name_idx);

        if (exact_idx != 0 && !hf.never_index) {
            usz n = encode_int(exact_idx, 7, 0x80, dst + pos, cap - pos);
            if (n == INVALID_HPACK) return INVALID_HPACK;
            pos += n;
            continue;
        }

        if (hf.never_index) {
            // Literal Header Field Never Indexed: 0001xxxx (4-bit prefix)
            usz n = encode_int(name_idx, 4, 0x10, dst + pos, cap - pos);
            if (n == INVALID_HPACK) return INVALID_HPACK;
            pos += n;
            if (name_idx == 0) {
                usz sn = encode_string(hf.name, hf.name_len, use_huffman, dst + pos, cap - pos);
                if (sn == INVALID_HPACK) return INVALID_HPACK;
                pos += sn;
            }
            usz sv = encode_string(hf.val, hf.val_len, use_huffman, dst + pos, cap - pos);
            if (sv == INVALID_HPACK) return INVALID_HPACK;
            pos += sv;
        } else {
            // Literal Header Field with Incremental Indexing: 01xxxxxx (6-bit prefix)
            usz n = encode_int(name_idx, 6, 0x40, dst + pos, cap - pos);
            if (n == INVALID_HPACK) return INVALID_HPACK;
            pos += n;
            if (name_idx == 0) {
                usz sn = encode_string(hf.name, hf.name_len, use_huffman, dst + pos, cap - pos);
                if (sn == INVALID_HPACK) return INVALID_HPACK;
                pos += sn;
            }
            usz sv = encode_string(hf.val, hf.val_len, use_huffman, dst + pos, cap - pos);
            if (sv == INVALID_HPACK) return INVALID_HPACK;
            pos += sv;
            hpack_table::dyn_insert(dt, hf.name, hf.name_len, hf.val, hf.val_len);
        }
    }
    return pos;
}

fn bool decode_header_block(
    hpack_table::DynamicTable* dt,
    huffman::HuffTrie* trie,
    char* src,
    usz len,
    usz max_allowed_size,
    HeaderField* out_headers,
    usz out_cap,
    usz* out_count,
    char* str_arena,
    usz arena_cap
) {
    usz off = 0;
    usz cnt = 0;
    usz arena_pos = 0;

    while (off < len) {
        char b = src[off];
        if ((b & 0x80) != 0) {
            // Indexed Header Field: 1xxxxxxx
            usz idx = 0;
            if (!decode_int(src, len, &off, 7, &idx) || idx == 0) return false;
            char* nm = null;
            char* vl = null;
            usz nlen = 0;
            usz vlen = 0;
            if (!hpack_table::get_entry(dt, idx, &nm, &nlen, &vl, &vlen)) return false;
            if (cnt >= out_cap || arena_pos + nlen + vlen > arena_cap) return false;
            char* dst_n = str_arena + arena_pos;
            for (usz i = 0; i < nlen; i++) dst_n[i] = nm[i];
            arena_pos += nlen;
            char* dst_v = str_arena + arena_pos;
            for (usz i = 0; i < vlen; i++) dst_v[i] = vl[i];
            arena_pos += vlen;
            out_headers[cnt++] = {
                dst_n, nlen,
                dst_v, vlen,
                false,
            };
        } else if ((b & 0xE0) == 0x20) {
            // Dynamic Table Size Update: 001xxxxx
            usz new_sz = 0;
            if (!decode_int(src, len, &off, 5, &new_sz)) return false;
            if (new_sz > max_allowed_size) return false;
            hpack_table::dyn_set_max_size(dt, new_sz);
        } else {
            bool do_index = false;
            bool never_idx = false;
            uint pbits = 4;
            if ((b & 0xC0) == 0x40) {
                do_index = true;
                pbits = 6;
            } else if ((b & 0xF0) == 0x10) {
                never_idx = true;
                pbits = 4;
            } else if ((b & 0xF0) == 0x00) {
                pbits = 4;
            } else {
                return false;
            }
            usz name_idx = 0;
            if (!decode_int(src, len, &off, pbits, &name_idx)) return false;
            if (cnt >= out_cap) return false;

            char* dst_n = str_arena + arena_pos;
            usz nlen = 0;
            if (name_idx == 0) {
                if (!decode_string(trie, src, len, &off, dst_n, arena_cap - arena_pos, &nlen)) return false;
                arena_pos += nlen;
            } else {
                char* nm = null;
                char* vl = null;
                usz dummy_v = 0;
                if (!hpack_table::get_entry(dt, name_idx, &nm, &nlen, &vl, &dummy_v)) return false;
                if (arena_pos + nlen > arena_cap) return false;
                for (usz i = 0; i < nlen; i++) dst_n[i] = nm[i];
                arena_pos += nlen;
            }

            char* dst_v = str_arena + arena_pos;
            usz vlen = 0;
            if (!decode_string(trie, src, len, &off, dst_v, arena_cap - arena_pos, &vlen)) return false;
            arena_pos += vlen;

            if (do_index) {
                hpack_table::dyn_insert(dt, dst_n, nlen, dst_v, vlen);
            }
            out_headers[cnt++] = {
                dst_n, nlen,
                dst_v, vlen,
                never_idx,
            };
        }
    }
    *out_count = cnt;
    return true;
}
