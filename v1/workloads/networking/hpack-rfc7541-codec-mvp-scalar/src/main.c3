module main;
import tables;
import huffman;
import hpack;

hpack::HpackCodec g_codec;
hpack::HeaderBlock g_in_blk;
hpack::HeaderBlock g_out_blk;
char[4096] g_wire;

fn ulong fnv1a64(ulong h, ulong v) @inline
{
    return (h ^ v) * 1099511628211;
}

fn void set_header(hpack::HeaderBlock* blk, int idx, char* name, ushort nlen, char* val, ushort vlen, bool sens)
{
    hpack::HeaderField* f = &blk.fields[idx];
    f.name_len = nlen;
    f.val_len = vlen;
    f.sensitive = sens;
    for (ushort i = 0; i < nlen; i++) f.name[i] = name[i];
    for (ushort i = 0; i < vlen; i++) f.val[i] = val[i];
}

// Verify RFC 7541 Appendix C.4.1 / C.6.1 Huffman vectors directly
fn bool verify_rfc_vectors()
{
    char[64] tmp;
    int elen = huffman::huffman_encode("www.example.com", 15, &tmp[0], 64);
    if (elen != 12) return false;
    const char[12] EXP_HOST = { 0xf1, 0xe3, 0xc2, 0xe5, 0xf2, 0x3a, 0x6b, 0xa0, 0xab, 0x90, 0xf4, 0xff };
    for (int i = 0; i < 12; i++)
    {
        if (tmp[i] != EXP_HOST[i]) return false;
    }

    char[64] dec;
    int dlen = huffman::huffman_decode(&tmp[0], 12, &dec[0], 64);
    if (dlen != 15) return false;
    if (!tables::bytes_eq(&dec[0], 15, "www.example.com", 15)) return false;

    // Verify invalid EOS / bad padding rejection
    const char[4] BAD_PAD = { 0x25, 0xa8, 0x49, 0x00 }; // trailing zero pad must fail
    if (huffman::huffman_decode(&BAD_PAD[0], 4, &dec[0], 64) >= 0) return false;

    return true;
}

fn void build_request_headers(int step, hpack::HeaderBlock* blk)
{
    const char*[4] PATHS = { "/v2/orders/checkout", "/v2/catalog/items?page=4&sort=asc", "/grpc.Auth/Verify", "/assets/app.8f2c1b.js" };
    const ushort[4] PLENS = { 19, 33, 17, 21 };
    const char*[4] AUTHS = { "api.gateway.internal", "cdn-edge-04.example.com", "mesh-east.prod.net", "auth.service.local" };
    const ushort[4] ALENS = { 20, 23, 18, 18 };

    int pi = step & 3;
    int ai = (step >> 2) & 3;
    int n = 0;

    set_header(blk, n++, ":method", 7, (step & 1) == 0 ? "GET" : "POST", (step & 1) == 0 ? 3 : 4, false);
    set_header(blk, n++, ":scheme", 7, "https", 5, false);
    set_header(blk, n++, ":path", 5, PATHS[pi], PLENS[pi], false);
    set_header(blk, n++, ":authority", 10, AUTHS[ai], ALENS[ai], false);
    set_header(blk, n++, "accept-encoding", 15, "gzip, deflate", 13, false);
    set_header(blk, n++, "user-agent", 10, "glorp-h2-client/2.4", 19, false);
    set_header(blk, n++, "content-type", 12, "application/grpc+proto", 22, false);

    // Varying dynamic header values to exercise ring insertion and eviction
    char[40] req_id;
    req_id[0] = 'r'; req_id[1] = 'e'; req_id[2] = 'q'; req_id[3] = '-';
    for (int k = 0; k < 16; k++)
    {
        uint nib = (((uint)step * 2654435761u + (uint)k * 40503u) >> (k & 7)) & 0xF;
        req_id[4 + k] = (char)((nib < 10) ? ('0' + nib) : ('a' + nib - 10));
    }
    set_header(blk, n++, "x-request-id", 12, &req_id[0], 20, false);

    // Sensitive header (Never Indexed)
    char[28] bearer;
    bearer[0] = 'B'; bearer[1] = 'e'; bearer[2] = 'a'; bearer[3] = 'r';
    bearer[4] = 'e'; bearer[5] = 'r'; bearer[6] = ' ';
    for (int k = 0; k < 16; k++)
    {
        bearer[7 + k] = (char)('A' + ((step + k * 5) % 26));
    }
    set_header(blk, n++, "authorization", 13, &bearer[0], 23, true);

    // Custom traceparent + regional routing header
    set_header(blk, n++, "x-region-pop", 12, (step % 3 == 0) ? "iad-01" : "fra-02", 6, false);
    set_header(blk, n++, "cache-control", 13, (step & 2) == 0 ? "no-cache" : "max-age=60, public", (step & 2) == 0 ? 8 : 18, false);

    // Exercise non-ASCII UTF-8 / high-symbol Huffman paths (10..28 bit codes)
    char[12] custom_tag;
    custom_tag[0] = 't'; custom_tag[1] = 'a'; custom_tag[2] = 'g'; custom_tag[3] = '|';
    custom_tag[4] = (char)(0xC3);
    custom_tag[5] = (char)(0xA9); // UTF-8 e-acute
    custom_tag[6] = '~';
    custom_tag[7] = (char)('0' + (step % 10));
    set_header(blk, n++, "x-custom-meta", 13, &custom_tag[0], 8, false);

    blk.count = n;
}

fn ulong benchmark() @export("benchmark")
{
    huffman::huffman_init();
    if (!verify_rfc_vectors())
    {
        return 0xDEAD0001;
    }

    hpack::codec_init(&g_codec, 4096);
    ulong h = 14695981039346656037;

    // Run 96 HTTP/2 header blocks with dynamic table size updates triggering evictions
    for (int step = 0; step < 96; step++)
    {
        if (step == 24) { hpack::codec_queue_size_update(&g_codec, 1024); }
        else if (step == 48) { hpack::codec_queue_size_update(&g_codec, 256); }
        else if (step == 72) { hpack::codec_queue_size_update(&g_codec, 4096); }

        build_request_headers(step, &g_in_blk);

        int wire_len = hpack::hpack_encode_block(&g_codec, &g_in_blk, &g_wire[0], 4096);
        if (wire_len <= 0)
        {
            return 0xDEAD0002 | ((ulong)step << 16);
        }

        int rc = hpack::hpack_decode_block(&g_codec, &g_wire[0], wire_len, &g_out_blk);
        if (rc != hpack::HPACK_OK || g_out_blk.count != g_in_blk.count)
        {
            return 0xDEAD0003 | ((ulong)step << 16) | ((ulong)(-rc) & 0xFF);
        }

        // Strict round-trip verification of every decoded header name/value + sensitivity
        for (int i = 0; i < g_in_blk.count; i++)
        {
            hpack::HeaderField* a = &g_in_blk.fields[i];
            hpack::HeaderField* b = &g_out_blk.fields[i];
            if (!tables::bytes_eq(&a.name[0], a.name_len, &b.name[0], b.name_len) ||
                !tables::bytes_eq(&a.val[0], a.val_len, &b.val[0], b.val_len) ||
                a.sensitive != b.sensitive)
            {
                return 0xDEAD0004 | ((ulong)step << 16) | (ulong)i;
            }
        }

        // Hash wire length, compressed octets, and dynamic table ring state
        h = fnv1a64(h, (ulong)wire_len | ((ulong)g_codec.dec_table.count << 16) |
                       ((ulong)g_codec.dec_table.size_bytes << 32));
        for (int w = 0; w < wire_len; w++)
        {
            h = fnv1a64(h, (ulong)((char)g_wire[w]));
        }
        h = fnv1a64(h, (ulong)g_codec.dec_table.evictions);
    }

    return h;
}
