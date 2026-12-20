module hpack;
import tables;
import huffman;

// RFC 7541 HPACK Integer Prefix Codec, Header Representation Encoder/Decoder

const int MAX_DECODED_HEADERS = 32;
const int HPACK_OK = 0;
const int HPACK_ERR_TRUNCATED = -1;
const int HPACK_ERR_INT_OVERFLOW = -2;
const int HPACK_ERR_BAD_INDEX = -3;
const int HPACK_ERR_HUFFMAN = -4;
const int HPACK_ERR_TABLE_SIZE = -5;

struct HeaderField
{
    char[64] name;
    ushort name_len;
    char[256] val;
    ushort val_len;
    bool sensitive;
}

struct HeaderBlock
{
    HeaderField[MAX_DECODED_HEADERS] fields;
    int count;
}

struct IntDecodeResult
{
    uint val;
    int next_pos;
    bool ok;
}

fn int encode_prefix_int(char* dst, int pos, int cap, char prefix_bits, char mask_high, uint val)
{
    if (pos >= cap) return -1;
    uint max_prefix = (1u << prefix_bits) - 1u;
    if (val < max_prefix)
    {
        dst[pos] = (char)(mask_high | (char)val);
        return pos + 1;
    }

    dst[pos] = (char)(mask_high | (char)max_prefix);
    pos += 1;
    val -= max_prefix;
    while (val >= 128)
    {
        if (pos >= cap) return -1;
        dst[pos] = (char)((val & 0x7Fu) | 0x80u);
        pos += 1;
        val >>= 7;
    }
    if (pos >= cap) return -1;
    dst[pos] = (char)(val & 0x7Fu);
    return pos + 1;
}

fn IntDecodeResult decode_prefix_int(char* src, int pos, int len, char prefix_bits)
{
    if (pos >= len) return { 0, 0, false };
    uint max_prefix = (1u << prefix_bits) - 1u;
    uint val = (uint)((char)src[pos]) & max_prefix;
    pos += 1;
    if (val < max_prefix)
    {
        return { val, pos, true };
    }

    uint m = 0;
    while (pos < len)
    {
        char b = (char)src[pos];
        pos += 1;
        if (m > 28) return { 0, 0, false };
        val += ((uint)(b & 0x7F)) << m;
        m += 7;
        if ((b & 0x80) == 0)
        {
            return { val, pos, true };
        }
    }
    return { 0, 0, false };
}

fn int encode_string(char* dst, int pos, int cap, char* str, ushort slen, bool allow_huffman)
{
    int hlen = allow_huffman ? huffman::huffman_encoded_len(str, (int)slen) : (int)slen + 1;
    bool use_huff = allow_huffman && (hlen < (int)slen);
    uint wire_len = use_huff ? (uint)hlen : (uint)slen;
    char hbit = use_huff ? 0x80 : 0x00;

    pos = encode_prefix_int(dst, pos, cap, 7, hbit, wire_len);
    if (pos < 0 || pos + (int)wire_len > cap) return -1;

    if (use_huff)
    {
        int written = huffman::huffman_encode(str, (int)slen, &dst[pos], cap - pos);
        if (written != (int)wire_len) return -1;
        return pos + written;
    }
    for (ushort i = 0; i < slen; i++)
    {
        dst[pos + (int)i] = str[i];
    }
    return pos + (int)slen;
}

fn int decode_string(char* src, int pos, int len, char* dst, int dst_cap, ushort* out_len)
{
    if (pos >= len) return -1;
    bool is_huff = (((char)src[pos]) & 0x80) != 0;
    IntDecodeResult ir = decode_prefix_int(src, pos, len, 7);
    if (!ir.ok) return -1;
    pos = ir.next_pos;
    int slen = (int)ir.val;
    if (pos + slen > len) return -1;

    if (is_huff)
    {
        int dlen = huffman::huffman_decode(&src[pos], slen, dst, dst_cap);
        if (dlen < 0) return -2;
        *out_len = (ushort)dlen;
        return pos + slen;
    }

    if (slen > dst_cap) return -1;
    for (int i = 0; i < slen; i++)
    {
        dst[i] = src[pos + i];
    }
    *out_len = (ushort)slen;
    return pos + slen;
}

struct HpackCodec
{
    tables::DynamicTable enc_table;
    tables::DynamicTable dec_table;
    uint settings_max_table_size;
    int pending_size_update;
}

fn void codec_init(HpackCodec* c, uint max_table_size)
{
    tables::dyn_init(&c.enc_table, max_table_size);
    tables::dyn_init(&c.dec_table, max_table_size);
    c.settings_max_table_size = max_table_size;
    c.pending_size_update = -1;
}

fn void codec_queue_size_update(HpackCodec* c, uint new_size)
{
    tables::dyn_set_max_size(&c.enc_table, new_size);
    c.pending_size_update = (int)new_size;
}

fn int hpack_encode_block(HpackCodec* c, HeaderBlock* blk, char* out, int out_cap)
{
    int pos = 0;

    if (c.pending_size_update >= 0)
    {
        pos = encode_prefix_int(out, pos, out_cap, 5, 0x20, (uint)c.pending_size_update);
        if (pos < 0) return -1;
        c.pending_size_update = -1;
    }

    for (int i = 0; i < blk.count; i++)
    {
        HeaderField* f = &blk.fields[i];
        tables::TableMatch m = tables::table_find(
            &c.enc_table, &f.name[0], f.name_len, &f.val[0], f.val_len
        );

        if (m.exact_idx > 0 && !f.sensitive)
        {
            // Section 6.1: Indexed Header Field (1xxxxxxx)
            pos = encode_prefix_int(out, pos, out_cap, 7, 0x80, m.exact_idx);
            if (pos < 0) return -1;
            continue;
        }

        if (f.sensitive)
        {
            // Section 6.2.3: Literal Header Field Never Indexed (0001xxxx)
            pos = encode_prefix_int(out, pos, out_cap, 4, 0x10, m.name_idx);
            if (pos < 0) return -1;
            if (m.name_idx == 0)
            {
                pos = encode_string(out, pos, out_cap, &f.name[0], f.name_len, true);
                if (pos < 0) return -1;
            }
            pos = encode_string(out, pos, out_cap, &f.val[0], f.val_len, true);
            if (pos < 0) return -1;
        }
        else if ((uint)f.name_len + (uint)f.val_len + tables::ENTRY_OVERHEAD <= c.enc_table.max_bytes)
        {
            // Section 6.2.1: Literal Header Field with Incremental Indexing (01xxxxxx)
            pos = encode_prefix_int(out, pos, out_cap, 6, 0x40, m.name_idx);
            if (pos < 0) return -1;
            if (m.name_idx == 0)
            {
                pos = encode_string(out, pos, out_cap, &f.name[0], f.name_len, true);
                if (pos < 0) return -1;
            }
            pos = encode_string(out, pos, out_cap, &f.val[0], f.val_len, true);
            if (pos < 0) return -1;
            tables::dyn_insert(&c.enc_table, &f.name[0], f.name_len, &f.val[0], f.val_len);
        }
        else
        {
            // Section 6.2.2: Literal Header Field without Indexing (0000xxxx)
            pos = encode_prefix_int(out, pos, out_cap, 4, 0x00, m.name_idx);
            if (pos < 0) return -1;
            if (m.name_idx == 0)
            {
                pos = encode_string(out, pos, out_cap, &f.name[0], f.name_len, true);
                if (pos < 0) return -1;
            }
            pos = encode_string(out, pos, out_cap, &f.val[0], f.val_len, true);
            if (pos < 0) return -1;
        }
    }

    return pos;
}

fn int hpack_decode_block(HpackCodec* c, char* wire, int wire_len, HeaderBlock* out_blk)
{
    out_blk.count = 0;
    int pos = 0;
    bool seen_header = false;

    while (pos < wire_len)
    {
        char b = (char)wire[pos];

        if ((b & 0x80) != 0)
        {
            // Indexed Header Field (1xxxxxxx)
            seen_header = true;
            IntDecodeResult ir = decode_prefix_int(wire, pos, wire_len, 7);
            if (!ir.ok) return HPACK_ERR_INT_OVERFLOW;
            pos = ir.next_pos;
            tables::HeaderView hv = tables::table_get(&c.dec_table, ir.val);
            if (!hv.valid) return HPACK_ERR_BAD_INDEX;

            if (out_blk.count < MAX_DECODED_HEADERS)
            {
                HeaderField* dst = &out_blk.fields[out_blk.count];
                dst.name_len = (hv.name_len <= 64) ? hv.name_len : 64;
                dst.val_len = (hv.val_len <= 256) ? hv.val_len : 256;
                for (ushort k = 0; k < dst.name_len; k++) dst.name[k] = hv.name[k];
                for (ushort k = 0; k < dst.val_len; k++) dst.val[k] = hv.val[k];
                dst.sensitive = false;
                out_blk.count += 1;
            }
        }
        else if ((b & 0x40) != 0)
        {
            // Literal Header Field with Incremental Indexing (01xxxxxx)
            seen_header = true;
            IntDecodeResult ir = decode_prefix_int(wire, pos, wire_len, 6);
            if (!ir.ok) return HPACK_ERR_INT_OVERFLOW;
            pos = ir.next_pos;

            if (out_blk.count >= MAX_DECODED_HEADERS) return HPACK_ERR_TRUNCATED;
            HeaderField* dst = &out_blk.fields[out_blk.count];
            dst.sensitive = false;

            if (ir.val > 0)
            {
                tables::HeaderView hv = tables::table_get(&c.dec_table, ir.val);
                if (!hv.valid) return HPACK_ERR_BAD_INDEX;
                dst.name_len = (hv.name_len <= 64) ? hv.name_len : 64;
                for (ushort k = 0; k < dst.name_len; k++) dst.name[k] = hv.name[k];
            }
            else
            {
                int np = decode_string(wire, pos, wire_len, &dst.name[0], 64, &dst.name_len);
                if (np == -2) return HPACK_ERR_HUFFMAN;
                if (np < 0) return HPACK_ERR_TRUNCATED;
                pos = np;
            }

            int vp = decode_string(wire, pos, wire_len, &dst.val[0], 256, &dst.val_len);
            if (vp == -2) return HPACK_ERR_HUFFMAN;
            if (vp < 0) return HPACK_ERR_TRUNCATED;
            pos = vp;

            tables::dyn_insert(&c.dec_table, &dst.name[0], dst.name_len, &dst.val[0], dst.val_len);
            out_blk.count += 1;
        }
        else if ((b & 0x20) != 0)
        {
            // Dynamic Table Size Update (001xxxxx) - RFC 7541 Section 6.3
            if (seen_header) return HPACK_ERR_TABLE_SIZE;
            IntDecodeResult ir = decode_prefix_int(wire, pos, wire_len, 5);
            if (!ir.ok) return HPACK_ERR_INT_OVERFLOW;
            if (ir.val > c.settings_max_table_size) return HPACK_ERR_TABLE_SIZE;
            pos = ir.next_pos;
            tables::dyn_set_max_size(&c.dec_table, ir.val);
        }
        else
        {
            // Literal without indexing (0000xxxx) or never indexed (0001xxxx)
            seen_header = true;
            bool never_idx = (b & 0x10) != 0;
            IntDecodeResult ir = decode_prefix_int(wire, pos, wire_len, 4);
            if (!ir.ok) return HPACK_ERR_INT_OVERFLOW;
            pos = ir.next_pos;

            if (out_blk.count >= MAX_DECODED_HEADERS) return HPACK_ERR_TRUNCATED;
            HeaderField* dst = &out_blk.fields[out_blk.count];
            dst.sensitive = never_idx;

            if (ir.val > 0)
            {
                tables::HeaderView hv = tables::table_get(&c.dec_table, ir.val);
                if (!hv.valid) return HPACK_ERR_BAD_INDEX;
                dst.name_len = (hv.name_len <= 64) ? hv.name_len : 64;
                for (ushort k = 0; k < dst.name_len; k++) dst.name[k] = hv.name[k];
            }
            else
            {
                int np = decode_string(wire, pos, wire_len, &dst.name[0], 64, &dst.name_len);
                if (np == -2) return HPACK_ERR_HUFFMAN;
                if (np < 0) return HPACK_ERR_TRUNCATED;
                pos = np;
            }

            int vp = decode_string(wire, pos, wire_len, &dst.val[0], 256, &dst.val_len);
            if (vp == -2) return HPACK_ERR_HUFFMAN;
            if (vp < 0) return HPACK_ERR_TRUNCATED;
            pos = vp;

            out_blk.count += 1;
        }
    }

    return HPACK_OK;
}
