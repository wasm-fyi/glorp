#include "codec.h"
#include "glorp_shim.h"
#include "zlib.h"
#include <string.h>

static voidpf glorp_zalloc(voidpf opaque, uInt items, uInt size) {
    DeflateAllocStats *st = (DeflateAllocStats *)opaque;
    size_t bytes = (size_t)items * (size_t)size;
    if (st) {
        st->alloc_calls++;
        st->total_bytes += (uint64_t)bytes;
    }
    return glorp_calloc((size_t)items, (size_t)size);
}

static void glorp_zfree(voidpf opaque, voidpf address) {
    DeflateAllocStats *st = (DeflateAllocStats *)opaque;
    if (st && address) {
        st->free_calls++;
    }
    glorp_free(address);
}

/* Parse the leading RFC 1951 block header bits directly from the raw bitstream:
 * bit 0: BFINAL, bits 1..2: BTYPE (0=stored, 1=fixed, 2=dynamic).
 * When BTYPE==2 (dynamic Huffman), extract HLIT (5b), HDIST (5b), HCLEN (4b). */
static uint32_t inspect_rfc1951_header(const uint8_t *buf, size_t len) {
    if (len < 3) __builtin_trap();
    uint32_t w = (uint32_t)buf[0] | ((uint32_t)buf[1] << 8) | ((uint32_t)buf[2] << 16);
    uint32_t bfinal = w & 1u;
    uint32_t btype = (w >> 1) & 3u;
    if (btype == 3u) __builtin_trap(); /* RFC 1951 reserved/invalid block type */

    uint32_t sig = (bfinal << 24) | (btype << 20);
    if (btype == 2u) {
        uint32_t hlit = ((w >> 3) & 0x1Fu) + 257u;
        uint32_t hdist = ((w >> 8) & 0x1Fu) + 1u;
        uint32_t hclen = ((w >> 13) & 0x0Fu) + 4u;
        sig ^= (hlit << 10) ^ (hdist << 4) ^ hclen;
    }
    return sig;
}

static DeflateRunResult run_raw_with_params(
    const uint8_t *src,
    size_t src_len,
    int level,
    int strategy,
    DeflateAllocStats *stats
) {
    size_t comp_cap = src_len + (src_len >> 3) + 1024u;
    uint8_t *comp_buf = (uint8_t *)glorp_malloc(comp_cap);
    uint8_t *decomp_buf = (uint8_t *)glorp_malloc(src_len + 64u);
    if (!comp_buf || !decomp_buf) __builtin_trap();

    uLong raw_crc = crc32(0L, Z_NULL, 0);
    raw_crc = crc32(raw_crc, src, (uInt)src_len);
    uLong raw_adler = adler32(0L, Z_NULL, 0);
    raw_adler = adler32(raw_adler, src, (uInt)src_len);

    /* 1. Streaming raw RFC 1951 Deflate (windowBits = -15 -> 32KB sliding window, no header) */
    z_stream def;
    memset(&def, 0, sizeof(def));
    def.zalloc = glorp_zalloc;
    def.zfree = glorp_zfree;
    def.opaque = stats;

    if (deflateInit2(&def, level, Z_DEFLATED, -15, 8, strategy) != Z_OK) {
        __builtin_trap();
    }

    size_t in_off = 0;
    size_t out_off = 0;
    const size_t chunk = 4096u;
    size_t midpoint = src_len / 2u;
    int flushed_mid = 0;

    while (in_off < src_len) {
        size_t take = src_len - in_off;
        if (take > chunk) take = chunk;
        def.next_in = (Bytef *)(src + in_off);
        def.avail_in = (uInt)take;
        in_off += take;

        int flush = Z_NO_FLUSH;
        if (!flushed_mid && in_off >= midpoint) {
            flush = Z_SYNC_FLUSH;
            flushed_mid = 1;
        }

        do {
            def.next_out = comp_buf + out_off;
            def.avail_out = (uInt)(comp_cap - out_off);
            int rc = deflate(&def, flush);
            if (rc != Z_OK && rc != Z_BUF_ERROR) __builtin_trap();
            out_off = (size_t)(def.next_out - comp_buf);
        } while (def.avail_out == 0);
    }

    for (;;) {
        def.next_in = Z_NULL;
        def.avail_in = 0;
        def.next_out = comp_buf + out_off;
        def.avail_out = (uInt)(comp_cap - out_off);
        int rc = deflate(&def, Z_FINISH);
        out_off = (size_t)(def.next_out - comp_buf);
        if (rc == Z_STREAM_END) break;
        if (rc != Z_OK) __builtin_trap();
    }

    if (deflateEnd(&def) != Z_OK) __builtin_trap();
    size_t comp_size = out_off;
    uint32_t hdr_meta = inspect_rfc1951_header(comp_buf, comp_size);

    /* 2. Streaming raw RFC 1951 Inflate in 2048-byte chunks */
    z_stream inf;
    memset(&inf, 0, sizeof(inf));
    inf.zalloc = glorp_zalloc;
    inf.zfree = glorp_zfree;
    inf.opaque = stats;

    if (inflateInit2(&inf, -15) != Z_OK) __builtin_trap();

    size_t cin_off = 0;
    size_t dout_off = 0;
    const size_t ichunk = 2048u;
    int irc = Z_OK;
    while (irc != Z_STREAM_END) {
        if (inf.avail_in == 0 && cin_off < comp_size) {
            size_t take = comp_size - cin_off;
            if (take > ichunk) take = ichunk;
            inf.next_in = comp_buf + cin_off;
            inf.avail_in = (uInt)take;
            cin_off += take;
        }
        inf.next_out = decomp_buf + dout_off;
        inf.avail_out = (uInt)(src_len + 64u - dout_off);
        irc = inflate(&inf, Z_NO_FLUSH);
        dout_off = (size_t)(inf.next_out - decomp_buf);
        if (irc != Z_OK && irc != Z_STREAM_END) __builtin_trap();
    }

    if (inflateEnd(&inf) != Z_OK) __builtin_trap();

    /* 3. Exact byte-for-byte & CRC32 verification */
    if (dout_off != src_len) __builtin_trap();
    if (memcmp(src, decomp_buf, src_len) != 0) __builtin_trap();

    uLong rt_crc = crc32(0L, Z_NULL, 0);
    rt_crc = crc32(rt_crc, decomp_buf, (uInt)dout_off);
    if (rt_crc != raw_crc) __builtin_trap();

    DeflateRunResult res;
    res.raw_size = src_len;
    res.compressed_size = comp_size;
    res.raw_crc32 = (uint32_t)raw_crc;
    res.roundtrip_crc32 = (uint32_t)rt_crc;
    res.adler32_val = (uint32_t)raw_adler;
    res.header_meta = hdr_meta;
    res.compressed_digest = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), comp_buf, comp_size);

    glorp_free(decomp_buf);
    glorp_free(comp_buf);
    return res;
}

DeflateRunResult deflate_run_raw_rfc1951(
    const DeflateCorpusSlice *slice,
    DeflateAllocStats *stats
) {
    return run_raw_with_params(slice->data, slice->size, slice->level, slice->strategy, stats);
}

DeflateRunResult deflate_run_fixed_huffman(
    const DeflateCorpusSlice *slice,
    DeflateAllocStats *stats
) {
    return run_raw_with_params(slice->data, slice->size, 4, Z_FIXED, stats);
}

DeflateRunResult deflate_run_gzip_multistream(
    const DeflateCorpusSet *corpora,
    DeflateAllocStats *stats
) {
    size_t total = 0;
    uLong combined_crc = crc32(0L, Z_NULL, 0);
    for (size_t i = 0; i < corpora->count; i++) {
        uLong part_crc = crc32(0L, Z_NULL, 0);
        part_crc = crc32(part_crc, corpora->slices[i].data, (uInt)corpora->slices[i].size);
        combined_crc = crc32_combine(combined_crc, part_crc, (z_off_t)corpora->slices[i].size);
        total += corpora->slices[i].size;
    }

    uint8_t *all = (uint8_t *)glorp_malloc(total);
    size_t comp_cap = total + (total >> 3) + 2048u;
    uint8_t *comp_buf = (uint8_t *)glorp_malloc(comp_cap);
    uint8_t *decomp_buf = (uint8_t *)glorp_malloc(total + 64u);
    if (!all || !comp_buf || !decomp_buf) __builtin_trap();

    size_t off = 0;
    for (size_t i = 0; i < corpora->count; i++) {
        memcpy(all + off, corpora->slices[i].data, corpora->slices[i].size);
        off += corpora->slices[i].size;
    }

    /* Verify crc32_combine matches full-buffer crc32 */
    uLong full_crc = crc32(0L, Z_NULL, 0);
    full_crc = crc32(full_crc, all, (uInt)total);
    if (full_crc != combined_crc) __builtin_trap();

    /* Compress as RFC 1952 gzip (windowBits = 15 + 16) */
    z_stream def;
    memset(&def, 0, sizeof(def));
    def.zalloc = glorp_zalloc;
    def.zfree = glorp_zfree;
    def.opaque = stats;
    if (deflateInit2(&def, 6, Z_DEFLATED, 15 + 16, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
        __builtin_trap();
    }

    def.next_in = all;
    def.avail_in = (uInt)total;
    def.next_out = comp_buf;
    def.avail_out = (uInt)comp_cap;
    if (deflate(&def, Z_FINISH) != Z_STREAM_END) __builtin_trap();
    size_t comp_size = (size_t)(def.next_out - comp_buf);
    if (deflateEnd(&def) != Z_OK) __builtin_trap();

    /* Verify gzip magic header (0x1F, 0x8B, CM=8) and embedded trailer CRC32 */
    if (comp_size < 18 || comp_buf[0] != 0x1Fu || comp_buf[1] != 0x8Bu || comp_buf[2] != 8u) {
        __builtin_trap();
    }
    uint32_t trailer_crc = (uint32_t)comp_buf[comp_size - 8] |
                           ((uint32_t)comp_buf[comp_size - 7] << 8) |
                           ((uint32_t)comp_buf[comp_size - 6] << 16) |
                           ((uint32_t)comp_buf[comp_size - 5] << 24);
    if (trailer_crc != (uint32_t)full_crc) __builtin_trap();

    /* Decompress gzip and verify */
    z_stream inf;
    memset(&inf, 0, sizeof(inf));
    inf.zalloc = glorp_zalloc;
    inf.zfree = glorp_zfree;
    inf.opaque = stats;
    if (inflateInit2(&inf, 15 + 16) != Z_OK) __builtin_trap();

    inf.next_in = comp_buf;
    inf.avail_in = (uInt)comp_size;
    inf.next_out = decomp_buf;
    inf.avail_out = (uInt)(total + 64u);
    if (inflate(&inf, Z_FINISH) != Z_STREAM_END) __builtin_trap();
    size_t out_len = (size_t)(inf.next_out - decomp_buf);
    if (inflateEnd(&inf) != Z_OK) __builtin_trap();

    if (out_len != total || memcmp(all, decomp_buf, total) != 0) __builtin_trap();

    DeflateRunResult res;
    res.raw_size = total;
    res.compressed_size = comp_size;
    res.raw_crc32 = (uint32_t)full_crc;
    res.roundtrip_crc32 = trailer_crc;
    res.adler32_val = (uint32_t)adler32(adler32(0L, Z_NULL, 0), decomp_buf, (uInt)out_len);
    res.header_meta = inspect_rfc1951_header(comp_buf + 10, comp_size - 18);
    res.compressed_digest = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), comp_buf, comp_size);

    glorp_free(decomp_buf);
    glorp_free(comp_buf);
    glorp_free(all);
    return res;
}

DeflateRunResult deflate_run_preset_dict(
    const DeflateCorpusSet *corpora,
    DeflateAllocStats *stats
) {
    /* Compress the tail half of the JSON corpus using the first 4KB as a preset dictionary */
    const DeflateCorpusSlice *s = &corpora->slices[0];
    const uint8_t *src = s->data + (s->size / 2u);
    size_t src_len = s->size - (s->size / 2u);

    size_t comp_cap = src_len + 1024u;
    uint8_t *comp_buf = (uint8_t *)glorp_malloc(comp_cap);
    uint8_t *decomp_buf = (uint8_t *)glorp_malloc(src_len + 64u);
    if (!comp_buf || !decomp_buf) __builtin_trap();

    z_stream def;
    memset(&def, 0, sizeof(def));
    def.zalloc = glorp_zalloc;
    def.zfree = glorp_zfree;
    def.opaque = stats;
    if (deflateInit2(&def, 7, Z_DEFLATED, 15, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
        __builtin_trap();
    }
    if (deflateSetDictionary(&def, corpora->preset_dict, (uInt)corpora->preset_dict_size) != Z_OK) {
        __builtin_trap();
    }
    uLong dict_adler = def.adler;

    def.next_in = (Bytef *)src;
    def.avail_in = (uInt)src_len;
    def.next_out = comp_buf;
    def.avail_out = (uInt)comp_cap;
    if (deflate(&def, Z_FINISH) != Z_STREAM_END) __builtin_trap();
    size_t comp_size = (size_t)(def.next_out - comp_buf);
    if (deflateEnd(&def) != Z_OK) __builtin_trap();

    z_stream inf;
    memset(&inf, 0, sizeof(inf));
    inf.zalloc = glorp_zalloc;
    inf.zfree = glorp_zfree;
    inf.opaque = stats;
    if (inflateInit2(&inf, 15) != Z_OK) __builtin_trap();

    inf.next_in = comp_buf;
    inf.avail_in = (uInt)comp_size;
    inf.next_out = decomp_buf;
    inf.avail_out = (uInt)(src_len + 64u);

    int rc = inflate(&inf, Z_NO_FLUSH);
    if (rc != Z_NEED_DICT || inf.adler != dict_adler) __builtin_trap();
    if (inflateSetDictionary(&inf, corpora->preset_dict, (uInt)corpora->preset_dict_size) != Z_OK) {
        __builtin_trap();
    }
    rc = inflate(&inf, Z_FINISH);
    if (rc != Z_STREAM_END) __builtin_trap();
    size_t out_len = (size_t)(inf.next_out - decomp_buf);
    if (inflateEnd(&inf) != Z_OK) __builtin_trap();

    if (out_len != src_len || memcmp(src, decomp_buf, src_len) != 0) __builtin_trap();

    uLong crc = crc32(crc32(0L, Z_NULL, 0), decomp_buf, (uInt)out_len);

    DeflateRunResult res;
    res.raw_size = src_len;
    res.compressed_size = comp_size;
    res.raw_crc32 = (uint32_t)crc;
    res.roundtrip_crc32 = (uint32_t)crc;
    res.adler32_val = (uint32_t)dict_adler;
    res.header_meta = (uint32_t)((comp_buf[0] << 8) | comp_buf[1]);
    res.compressed_digest = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), comp_buf, comp_size);

    glorp_free(decomp_buf);
    glorp_free(comp_buf);
    return res;
}
