#include "woff2_types.h"
#include <brotli/decode.h>
#include <brotli/encode.h>
#include <wasm_simd128.h>

static const uint32_t kKnownTags[63] = {
    0x636d6170u, 0x68656164u, 0x68686561u, 0x686d7478u, /* cmap, head, hhea, hmtx */
    0x6d617870u, 0x6e616d65u, 0x4f532f32u, 0x706f7374u, /* maxp, name, OS/2, post */
    0x63767420u, 0x6670676du, 0x676c7966u, 0x6c6f6361u, /* cvt , fpgm, glyf, loca */
    0x70726570u, 0x43464620u, 0x564f5247u, 0x45424454u, /* prep, CFF , VORG, EBDT */
    0x45424c43u, 0x67617370u, 0x68646d78u, 0x6b65726eu, /* EBLC, gasp, hdmx, kern */
    0x4c545348u, 0x50434c54u, 0x56444d58u, 0x76686561u, /* LTSH, PCLT, VDMX, vhea */
    0x766d7478u, 0x42415345u, 0x47444546u, 0x47504f53u, /* vmtx, BASE, GDEF, GPOS */
    0x47535542u, 0x45425343u, 0x4a535446u, 0x4d415448u, /* GSUB, EBSC, JSTF, MATH */
    0x43424454u, 0x43424c43u, 0x434f4c52u, 0x4350414cu, /* CBDT, CBLC, COLR, CPAL */
    0x53564720u, 0x73626978u, 0x61636e74u, 0x61766172u, /* SVG , sbix, acnt, avar */
    0x62646174u, 0x626c6f63u, 0x62736c6eu, 0x63766172u, /* bdat, bloc, bsln, cvar */
    0x66647363u, 0x66656174u, 0x666d7478u, 0x66766172u, /* fdsc, feat, fmtx, fvar */
    0x67766172u, 0x68737479u, 0x6a757374u, 0x6c636172u, /* gvar, hsty, just, lcar */
    0x6d6f7274u, 0x6d6f7278u, 0x6f706264u, 0x70726f70u, /* mort, morx, opbd, prop */
    0x7472616bu, 0x5a617066u, 0x53696c66u, 0x476c6174u, /* trak, Zapf, Silf, Glat */
    0x476c6f63u, 0x46656174u, 0x53696c6cu              /* Gloc, Feat, Sill */
};

static int find_known_tag(uint32_t tag) {
    for (int i = 0; i < 63; i++) {
        if (kKnownTags[i] == tag) return i;
    }
    return 63;
}

/* SIMD128 accelerated OpenType big-endian uint32 table checksum */
uint32_t sfnt_compute_checksum_simd(const uint8_t *data, size_t len) {
    v128_t acc = wasm_i32x4_const_splat(0);
    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t raw = wasm_v128_load(data + i);
        v128_t bswapped = wasm_i8x16_shuffle(raw, raw,
            3, 2, 1, 0,
            7, 6, 5, 4,
            11, 10, 9, 8,
            15, 14, 13, 12);
        acc = wasm_i32x4_add(acc, bswapped);
    }
    uint32_t sum = (uint32_t)wasm_i32x4_extract_lane(acc, 0)
                 + (uint32_t)wasm_i32x4_extract_lane(acc, 1)
                 + (uint32_t)wasm_i32x4_extract_lane(acc, 2)
                 + (uint32_t)wasm_i32x4_extract_lane(acc, 3);

    for (; i + 4 <= len; i += 4) {
        sum += be32(data + i);
    }
    if (i < len) {
        uint8_t tail[4] = { 0, 0, 0, 0 };
        for (size_t k = 0; i + k < len; k++) tail[k] = data[i + k];
        sum += be32(tail);
    }
    return sum;
}

static void *brotli_alloc_cb(void *opaque, size_t size) {
    (void)opaque;
    return glorp_malloc(size);
}

static void brotli_free_cb(void *opaque, void *address) {
    (void)opaque;
    glorp_free(address);
}

int woff2_build_font_container(
    uint16_t num_glyphs, uint16_t index_format, uint32_t seed,
    uint8_t *out_woff2, size_t out_cap, size_t *out_len
) {
    /* Build 10 tables in SFNT order: OS/2, cmap, glyf, head, hhea, hmtx, loca, maxp, name, post */
    uint8_t *t_os2  = (uint8_t *)glorp_malloc(96);
    uint8_t *t_cmap = (uint8_t *)glorp_malloc(64);
    uint8_t *t_head = (uint8_t *)glorp_malloc(54);
    uint8_t *t_hhea = (uint8_t *)glorp_malloc(36);
    uint8_t *t_hmtx = (uint8_t *)glorp_malloc((size_t)num_glyphs * 4u);
    uint8_t *t_maxp = (uint8_t *)glorp_malloc(32);
    uint8_t *t_name = (uint8_t *)glorp_malloc(64);
    uint8_t *t_post = (uint8_t *)glorp_malloc(32);
    size_t tglyf_cap = (size_t)num_glyphs * 280u + 1024u;
    uint8_t *t_glyf = (uint8_t *)glorp_malloc(tglyf_cap);

    memset(t_os2, 0, 96);
    wbe16(t_os2 + 0, 4); wbe16(t_os2 + 2, 560); wbe16(t_os2 + 4, 400); wbe16(t_os2 + 6, 5);

    memset(t_cmap, 0, 64);
    wbe16(t_cmap + 0, 0); wbe16(t_cmap + 2, 1); /* 1 subtable */
    wbe16(t_cmap + 4, 3); wbe16(t_cmap + 6, 1); wbe32(t_cmap + 8, 12);
    wbe16(t_cmap + 12, 4); wbe16(t_cmap + 14, 32); /* format 4 */
    wbe16(t_cmap + 18, 4); /* segCountX2 = 4 (2 segments) */

    memset(t_head, 0, 54);
    wbe32(t_head + 0, 0x00010000u);
    wbe32(t_head + 4, 0x00010000u);
    wbe32(t_head + 12, 0x5F0F3CF5u);
    wbe16(t_head + 16, 0x000Bu);
    wbe16(t_head + 18, 1000);
    wbe16(t_head + 50, index_format);

    memset(t_hhea, 0, 36);
    wbe32(t_hhea + 0, 0x00010000u);
    wbe16(t_hhea + 4, 800);
    wbe16(t_hhea + 6, (uint16_t)(int16_t)-200);
    wbe16(t_hhea + 34, num_glyphs);

    for (uint16_t g = 0; g < num_glyphs; g++) {
        wbe16(t_hmtx + (size_t)g * 4u, (uint16_t)(520u + (g * 19u) % 200u));
        wbe16(t_hmtx + (size_t)g * 4u + 2u, 35u);
    }

    memset(t_maxp, 0, 32);
    wbe32(t_maxp + 0, 0x00010000u);
    wbe16(t_maxp + 4, num_glyphs);
    wbe16(t_maxp + 6, 32);
    wbe16(t_maxp + 8, 4);

    memset(t_name, 0, 64);
    wbe16(t_name + 2, 1); wbe16(t_name + 4, 18);
    memcpy(t_name + 18, "GlorpWoff2Font", 14);

    memset(t_post, 0, 32);
    wbe32(t_post + 0, 0x00030000u);

    size_t tglyf_len = woff2_build_sample_transformed_glyf(num_glyphs, index_format, seed, t_glyf, tglyf_cap);
    size_t loca_orig_len = (size_t)(num_glyphs + 1u) * (index_format == 0 ? 2u : 4u);

    typedef struct {
        uint32_t tag;
        const uint8_t *ptr;
        uint32_t orig_len;
        uint32_t xform_len;
        bool has_xform;
    } BuildTab;

    BuildTab tabs[10] = {
        { TAG_OS2,  t_os2,  96,  96,  false },
        { TAG_CMAP, t_cmap, 64,  64,  false },
        { TAG_GLYF, t_glyf, (uint32_t)(tglyf_len + 256u), (uint32_t)tglyf_len, true },
        { TAG_HEAD, t_head, 54,  54,  false },
        { TAG_HHEA, t_hhea, 36,  36,  false },
        { TAG_HMTX, t_hmtx, (uint32_t)(num_glyphs * 4u), (uint32_t)(num_glyphs * 4u), false },
        { TAG_LOCA, NULL,   (uint32_t)loca_orig_len, 0, true },
        { TAG_MAXP, t_maxp, 32,  32,  false },
        { TAG_NAME, t_name, 64,  64,  false },
        { TAG_POST, t_post, 32,  32,  false },
    };

    /* Concatenate uncompressed payload stream */
    size_t raw_cap = 96 + 64 + tglyf_len + 54 + 36 + num_glyphs * 4u + 32 + 64 + 32 + 64;
    uint8_t *raw_stream = (uint8_t *)glorp_malloc(raw_cap);
    size_t raw_len = 0;
    for (int i = 0; i < 10; i++) {
        if (tabs[i].xform_len > 0 && tabs[i].ptr) {
            memcpy(raw_stream + raw_len, tabs[i].ptr, tabs[i].xform_len);
            raw_len += tabs[i].xform_len;
        }
    }

    /* Compress payload stream using Google Brotli encoder (vendor/brotli) */
    size_t comp_cap = BrotliEncoderMaxCompressedSize(raw_len) + 64u;
    uint8_t *comp_buf = (uint8_t *)glorp_malloc(comp_cap);
    size_t comp_len = comp_cap;
    BROTLI_BOOL ok = BrotliEncoderCompress(
        4, BROTLI_DEFAULT_WINDOW, BROTLI_MODE_GENERIC,
        raw_len, raw_stream, &comp_len, comp_buf
    );
    if (!ok) return -1;

    ByteWriter w;
    bw_init(&w, out_woff2, out_cap);
    bw_u32(&w, WOFF2_SIGNATURE);
    bw_u32(&w, SFNT_TRUETYPE);
    size_t length_pos = w.pos;
    bw_u32(&w, 0); /* length (patch) */
    bw_u16(&w, 10); /* numTables */
    bw_u16(&w, 0);  /* reserved */
    bw_u32(&w, (uint32_t)(raw_len + loca_orig_len + 512u)); /* totalSfntSize hint */
    bw_u32(&w, (uint32_t)comp_len); /* totalCompressedSize */
    bw_u16(&w, 1); bw_u16(&w, 0);   /* major/minor */
    bw_u32(&w, 0); bw_u32(&w, 0); bw_u32(&w, 0); /* meta */
    bw_u32(&w, 0); bw_u32(&w, 0);   /* priv */

    for (int i = 0; i < 10; i++) {
        int known = find_known_tag(tabs[i].tag);
        uint8_t flags = (uint8_t)(known & 0x3Fu);
        if (!tabs[i].has_xform && (tabs[i].tag == TAG_GLYF || tabs[i].tag == TAG_LOCA)) {
            flags |= (3u << 6); /* non-transformed for glyf/loca */
        }
        bw_u8(&w, flags);
        if (known == 63) bw_u32(&w, tabs[i].tag);
        write_uint_base128(&w, tabs[i].orig_len);
        if (tabs[i].has_xform) {
            write_uint_base128(&w, tabs[i].xform_len);
        }
    }

    bw_bytes(&w, comp_buf, comp_len);
    bw_align4(&w);
    wbe32(out_woff2 + length_pos, (uint32_t)w.pos);
    *out_len = w.pos;
    return 0;
}

int woff2_to_sfnt(
    const uint8_t *woff2, size_t woff2_len,
    uint8_t **out_sfnt, size_t *out_sfnt_len
) {
    if (woff2_len < 48) return -1;
    ByteReader r = { woff2, woff2_len, 0 };
    uint32_t sig = 0, flavor = 0, total_len = 0;
    uint16_t num_tables = 0, reserved = 0;
    uint32_t total_sfnt_sz = 0, total_comp_sz = 0;

    br_u32(&r, &sig);
    br_u32(&r, &flavor);
    br_u32(&r, &total_len);
    br_u16(&r, &num_tables);
    br_u16(&r, &reserved);
    br_u32(&r, &total_sfnt_sz);
    br_u32(&r, &total_comp_sz);
    r.pos = 48;

    if (sig != WOFF2_SIGNATURE || num_tables == 0 || num_tables > 32) return -2;

    Woff2Table tabs[32];
    size_t uncomp_stream_sz = 0;
    for (uint16_t i = 0; i < num_tables; i++) {
        uint8_t flags = 0;
        if (!br_u8(&r, &flags)) return -3;
        uint8_t known = flags & 0x3Fu;
        uint32_t tag = (known == 63u) ? 0u : kKnownTags[known];
        if (known == 63u && !br_u32(&r, &tag)) return -4;

        uint32_t orig_len = 0;
        if (!read_uint_base128(&r, &orig_len)) return -5;

        uint8_t xform_ver = (flags >> 6) & 3u;
        bool has_xform = (tag == TAG_GLYF || tag == TAG_LOCA) ? (xform_ver == 0u) : (xform_ver != 0u);
        uint32_t xform_len = orig_len;
        if (has_xform) {
            if (!read_uint_base128(&r, &xform_len)) return -6;
        }
        tabs[i].tag = tag;
        tabs[i].orig_length = orig_len;
        tabs[i].transform_length = xform_len;
        tabs[i].has_transform = has_xform;
        tabs[i].transform_version = xform_ver;
        tabs[i].src_data = NULL;
        uncomp_stream_sz += xform_len;
    }

    if (r.pos + total_comp_sz > woff2_len) return -7;
    const uint8_t *comp_ptr = woff2 + r.pos;

    /* Decompress entire font table stream using vendor/brotli */
    BrotliDecoderState *dec = BrotliDecoderCreateInstance(brotli_alloc_cb, brotli_free_cb, NULL);
    if (!dec) return -8;

    uint8_t *uncomp_buf = (uint8_t *)glorp_malloc(uncomp_stream_sz + 16u);
    size_t avail_in = total_comp_sz;
    const uint8_t *next_in = comp_ptr;
    size_t avail_out = uncomp_stream_sz;
    uint8_t *next_out = uncomp_buf;
    BrotliDecoderResult dres = BrotliDecoderDecompressStream(dec, &avail_in, &next_in, &avail_out, &next_out, NULL);
    BrotliDecoderDestroyInstance(dec);
    if (dres != BROTLI_DECODER_RESULT_SUCCESS || avail_out != 0) return -9;

    /* Slice decompressed stream into table buffers */
    size_t cursor = 0;
    int glyf_idx = -1, loca_idx = -1, head_idx = -1;
    for (uint16_t i = 0; i < num_tables; i++) {
        tabs[i].src_data = uncomp_buf + cursor;
        cursor += tabs[i].transform_length;
        if (tabs[i].tag == TAG_GLYF) glyf_idx = i;
        else if (tabs[i].tag == TAG_LOCA) loca_idx = i;
        else if (tabs[i].tag == TAG_HEAD) head_idx = i;
    }

    /* Reconstruct transformed glyf + loca tables */
    uint8_t *rec_glyf = NULL, *rec_loca = NULL;
    size_t rec_glyf_len = 0, rec_loca_len = 0;
    uint16_t rec_nglyphs = 0, rec_idx_fmt = 0;
    if (glyf_idx >= 0 && tabs[glyf_idx].has_transform) {
        if (!woff2_reconstruct_glyf_loca(
                tabs[glyf_idx].src_data, tabs[glyf_idx].transform_length,
                &rec_glyf, &rec_glyf_len, &rec_loca, &rec_loca_len,
                &rec_nglyphs, &rec_idx_fmt)) {
            return -10;
        }
        tabs[glyf_idx].src_data = rec_glyf;
        tabs[glyf_idx].orig_length = (uint32_t)rec_glyf_len;
        if (loca_idx >= 0) {
            tabs[loca_idx].src_data = rec_loca;
            tabs[loca_idx].orig_length = (uint32_t)rec_loca_len;
        }
    }

    /* Compute total SFNT output size */
    size_t sfnt_hdr_sz = 12u + (size_t)num_tables * 16u;
    size_t sfnt_total = sfnt_hdr_sz;
    for (uint16_t i = 0; i < num_tables; i++) {
        sfnt_total += (tabs[i].orig_length + 3u) & ~3u;
    }

    uint8_t *sfnt = (uint8_t *)glorp_malloc(sfnt_total);
    memset(sfnt, 0, sfnt_total);

    /* Sort table indices ascending by tag (SFNT spec requirement) */
    uint16_t order[32];
    for (uint16_t i = 0; i < num_tables; i++) order[i] = i;
    for (uint16_t i = 1; i < num_tables; i++) {
        uint16_t k = order[i];
        int j = (int)i - 1;
        while (j >= 0 && tabs[order[j]].tag > tabs[k].tag) {
            order[j + 1] = order[j];
            j--;
        }
        order[j + 1] = k;
    }

    /* Write SFNT offset table */
    uint16_t search_range = 16, entry_sel = 0;
    while ((uint16_t)(search_range * 2u) <= (uint16_t)(num_tables * 16u)) {
        search_range *= 2u;
        entry_sel++;
    }
    uint16_t range_shift = (uint16_t)(num_tables * 16u - search_range);
    wbe32(sfnt + 0, flavor);
    wbe16(sfnt + 4, num_tables);
    wbe16(sfnt + 6, search_range);
    wbe16(sfnt + 8, entry_sel);
    wbe16(sfnt + 10, range_shift);

    /* Copy tables & compute per-table SIMD128 SFNT checksums */
    size_t data_off = sfnt_hdr_sz;
    for (uint16_t si = 0; si < num_tables; si++) {
        Woff2Table *tb = &tabs[order[si]];
        tb->sfnt_offset = (uint32_t)data_off;
        if (tb->orig_length > 0 && tb->src_data) {
            memcpy(sfnt + data_off, tb->src_data, tb->orig_length);
        }
        if (tb->tag == TAG_HEAD && tb->orig_length >= 12) {
            wbe32(sfnt + data_off + 8, 0u); /* clear checkSumAdjustment before hashing */
        }
        size_t padded = (tb->orig_length + 3u) & ~3u;
        tb->sfnt_checksum = sfnt_compute_checksum_simd(sfnt + data_off, padded);

        size_t rec_off = 12u + (size_t)si * 16u;
        wbe32(sfnt + rec_off + 0, tb->tag);
        wbe32(sfnt + rec_off + 4, tb->sfnt_checksum);
        wbe32(sfnt + rec_off + 8, tb->sfnt_offset);
        wbe32(sfnt + rec_off + 12, tb->orig_length);

        data_off += padded;
    }

    /* Compute whole-font checksum and patch head.checkSumAdjustment */
    if (head_idx >= 0 && tabs[head_idx].orig_length >= 12) {
        uint32_t whole_sum = sfnt_compute_checksum_simd(sfnt, sfnt_total);
        uint32_t adj = SFNT_CHECKSUM_MAGIC - whole_sum;
        wbe32(sfnt + tabs[head_idx].sfnt_offset + 8, adj);
    }

    *out_sfnt = sfnt;
    *out_sfnt_len = sfnt_total;
    return 0;
}
