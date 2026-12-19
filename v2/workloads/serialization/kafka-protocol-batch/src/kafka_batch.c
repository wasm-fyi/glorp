#include "kafka_batch.h"
#include "crc32c.h"
#include "glorp_shim.h"
#include "miniz.h"
#include "lz4frame.h"
#include <string.h>

static void put_be16(uint8_t* p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xFFu);
}

static void put_be32(uint8_t* p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static void put_be64(uint8_t* p, uint64_t v) {
    put_be32(p, (uint32_t)(v >> 32));
    put_be32(p + 4, (uint32_t)(v & 0xFFFFFFFFu));
}

static uint16_t get_be16(const uint8_t* p) {
    return ((uint16_t)p[0] << 8) | (uint16_t)p[1];
}

static uint32_t get_be32(const uint8_t* p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint64_t get_be64(const uint8_t* p) {
    return ((uint64_t)get_be32(p) << 32) | (uint64_t)get_be32(p + 4);
}

static size_t write_uvarint64(uint8_t* dst, size_t cap, uint64_t v) {
    size_t n = 0;
    while (v >= 0x80u) {
        if (n >= cap) return 0;
        dst[n++] = (uint8_t)((v & 0x7Fu) | 0x80u);
        v >>= 7;
    }
    if (n >= cap) return 0;
    dst[n++] = (uint8_t)v;
    return n;
}

static size_t write_varint64(uint8_t* dst, size_t cap, int64_t v) {
    uint64_t zz = ((uint64_t)v << 1) ^ (uint64_t)(v >> 63);
    return write_uvarint64(dst, cap, zz);
}

static int read_varint64(const uint8_t* src, size_t len, size_t* pos, int64_t* out) {
    uint64_t res = 0;
    uint32_t shift = 0;
    while (*pos < len) {
        uint8_t b = src[(*pos)++];
        res |= (uint64_t)(b & 0x7Fu) << shift;
        if ((b & 0x80u) == 0) {
            *out = (int64_t)((res >> 1) ^ (~(res & 1u) + 1u));
            return 1;
        }
        shift += 7;
        if (shift >= 64) return 0;
    }
    return 0;
}

typedef size_t (*CompressFn)(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap);
typedef size_t (*DecompressFn)(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap);

static size_t codec_none_comp(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    if (src_len > dst_cap) return 0;
    memcpy(dst, src, src_len);
    return src_len;
}

static size_t codec_none_decomp(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    if (src_len > dst_cap) return 0;
    memcpy(dst, src, src_len);
    return src_len;
}

static size_t codec_zlib_comp(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    return tdefl_compress_mem_to_mem(dst, dst_cap, src, src_len, TDEFL_WRITE_ZLIB_HEADER | TDEFL_DEFAULT_MAX_PROBES);
}

static size_t codec_zlib_decomp(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    size_t res = tinfl_decompress_mem_to_mem(dst, dst_cap, src, src_len, TINFL_FLAG_PARSE_ZLIB_HEADER);
    return (res == TINFL_DECOMPRESS_MEM_TO_MEM_FAILED) ? 0 : res;
}

static size_t codec_lz4_comp(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    LZ4F_preferences_t prefs;
    memset(&prefs, 0, sizeof(prefs));
    prefs.frameInfo.contentSize = (unsigned long long)src_len;
    size_t bound = LZ4F_compressFrameBound(src_len, &prefs);
    if (bound > dst_cap) return 0;
    size_t csz = LZ4F_compressFrame(dst, dst_cap, src, src_len, &prefs);
    if (LZ4F_isError(csz)) return 0;
    return csz;
}

static size_t codec_lz4_decomp(const uint8_t* src, size_t src_len, uint8_t* dst, size_t dst_cap) {
    LZ4F_dctx* dctx = NULL;
    if (LZ4F_isError(LZ4F_createDecompressionContext(&dctx, LZ4F_VERSION))) return 0;
    size_t dst_sz = dst_cap;
    size_t src_sz = src_len;
    size_t ret = LZ4F_decompress(dctx, dst, &dst_sz, src, &src_sz, NULL);
    LZ4F_freeDecompressionContext(dctx);
    if (LZ4F_isError(ret) || ret != 0 || src_sz != src_len) return 0;
    return dst_sz;
}

static size_t encode_single_record(const KafkaRecordInput* r, uint8_t* dst, size_t cap) {
    uint8_t body[8192];
    size_t bp = 0;
    body[bp++] = 0; // attributes (must be 0 in v2 record)
    size_t n = write_varint64(body + bp, sizeof(body) - bp, r->timestamp_delta);
    if (!n) return 0;
    bp += n;
    n = write_varint64(body + bp, sizeof(body) - bp, (int64_t)r->offset_delta);
    if (!n) return 0;
    bp += n;
    n = write_varint64(body + bp, sizeof(body) - bp, (int64_t)r->key_len);
    if (!n) return 0;
    bp += n;
    if (r->key_len > 0) {
        if (bp + (size_t)r->key_len > sizeof(body)) return 0;
        memcpy(body + bp, r->key, (size_t)r->key_len);
        bp += (size_t)r->key_len;
    }
    n = write_varint64(body + bp, sizeof(body) - bp, (int64_t)r->val_len);
    if (!n) return 0;
    bp += n;
    if (r->val_len > 0) {
        if (bp + (size_t)r->val_len > sizeof(body)) return 0;
        memcpy(body + bp, r->val, (size_t)r->val_len);
        bp += (size_t)r->val_len;
    }
    n = write_varint64(body + bp, sizeof(body) - bp, (int64_t)r->num_headers);
    if (!n) return 0;
    bp += n;
    for (int32_t h = 0; h < r->num_headers; h++) {
        n = write_varint64(body + bp, sizeof(body) - bp, (int64_t)r->headers[h].key_len);
        if (!n) return 0;
        bp += n;
        if (bp + r->headers[h].key_len > sizeof(body)) return 0;
        memcpy(body + bp, r->headers[h].key, r->headers[h].key_len);
        bp += r->headers[h].key_len;

        n = write_varint64(body + bp, sizeof(body) - bp, (int64_t)r->headers[h].val_len);
        if (!n) return 0;
        bp += n;
        if (bp + r->headers[h].val_len > sizeof(body)) return 0;
        memcpy(body + bp, r->headers[h].val, r->headers[h].val_len);
        bp += r->headers[h].val_len;
    }

    size_t lp = write_varint64(dst, cap, (int64_t)bp);
    if (!lp || lp + bp > cap) return 0;
    memcpy(dst + lp, body, bp);
    return lp + bp;
}

static uint8_t g_scratch_recs[131072];

size_t kafka_encode_batch(
    const KafkaBatchMeta* meta,
    const KafkaRecordInput* records,
    int32_t num_records,
    uint8_t* out_buf,
    size_t out_cap
) {
    if (out_cap < KAFKA_BATCH_HEADER_SIZE || num_records <= 0) return 0;

    uint8_t* raw_recs = g_scratch_recs;

    size_t raw_len = 0;
    for (int32_t i = 0; i < num_records; i++) {
        size_t rn = encode_single_record(&records[i], raw_recs + raw_len, 131072 - raw_len);
        if (!rn) return 0;
        raw_len += rn;
    }

    static const CompressFn comp_table[4] = {
        codec_none_comp,
        codec_zlib_comp,
        NULL,
        codec_lz4_comp,
    };
    uint32_t codec = meta->attributes & 0x07u;
    if (codec > 3 || comp_table[codec] == NULL) return 0;

    size_t payload_len = comp_table[codec](raw_recs, raw_len, out_buf + KAFKA_BATCH_HEADER_SIZE, out_cap - KAFKA_BATCH_HEADER_SIZE);
    if (payload_len == 0) return 0;

    size_t total_len = KAFKA_BATCH_HEADER_SIZE + payload_len;
    int32_t batch_length = (int32_t)(total_len - 12); // bytes after baseOffset(8) + batchLength(4)

    put_be64(out_buf + 0, (uint64_t)meta->base_offset);
    put_be32(out_buf + 8, (uint32_t)batch_length);
    put_be32(out_buf + 12, (uint32_t)meta->partition_leader_epoch);
    out_buf[16] = KAFKA_MAGIC_V2;
    // CRC placeholder at 17..20
    put_be16(out_buf + 21, meta->attributes);
    put_be32(out_buf + 23, (uint32_t)records[num_records - 1].offset_delta);
    put_be64(out_buf + 27, (uint64_t)meta->base_timestamp);
    put_be64(out_buf + 35, (uint64_t)meta->max_timestamp);
    put_be64(out_buf + 43, (uint64_t)meta->producer_id);
    put_be16(out_buf + 51, (uint16_t)meta->producer_epoch);
    put_be32(out_buf + 53, (uint32_t)meta->base_sequence);
    put_be32(out_buf + 57, (uint32_t)num_records);

    // CRC32C covers attributes (offset 21) through end of batch
    uint32_t crc = crc32c_compute(out_buf + 21, total_len - 21);
    put_be32(out_buf + 17, crc);
    return total_len;
}

int kafka_decode_and_verify_batch(
    const uint8_t* batch,
    size_t batch_bytes,
    uint64_t* out_hash,
    int32_t* out_ratio_bps,
    int32_t* out_records
) {
    if (batch_bytes < KAFKA_BATCH_HEADER_SIZE) return 0;
    int32_t batch_length = (int32_t)get_be32(batch + 8);
    if ((size_t)batch_length + 12 != batch_bytes) return 0;
    if (batch[16] != KAFKA_MAGIC_V2) return 0;

    uint32_t stored_crc = get_be32(batch + 17);
    uint32_t calc_crc = crc32c_compute(batch + 21, batch_bytes - 21);
    if (stored_crc != calc_crc) return 0;

    uint16_t attrs = get_be16(batch + 21);
    int32_t last_off_delta = (int32_t)get_be32(batch + 23);
    int64_t base_ts = (int64_t)get_be64(batch + 27);
    int64_t max_ts = (int64_t)get_be64(batch + 35);
    int64_t prod_id = (int64_t)get_be64(batch + 43);
    int16_t prod_epoch = (int16_t)get_be16(batch + 51);
    int32_t base_seq = (int32_t)get_be32(batch + 53);
    int32_t rec_count = (int32_t)get_be32(batch + 57);
    if (rec_count <= 0) return 0;

    static const DecompressFn decomp_table[4] = {
        codec_none_decomp,
        codec_zlib_decomp,
        NULL,
        codec_lz4_decomp,
    };
    uint32_t codec = attrs & 0x07u;
    if (codec > 3 || decomp_table[codec] == NULL) return 0;

    uint8_t* raw_recs = g_scratch_recs;

    size_t comp_len = batch_bytes - KAFKA_BATCH_HEADER_SIZE;
    size_t raw_len = decomp_table[codec](batch + KAFKA_BATCH_HEADER_SIZE, comp_len, raw_recs, 131072);
    if (raw_len == 0) return 0;

    // Quantize compression ratio (compressed / raw * 10000 bps) with saturating float-to-int
    double ratio = ((double)comp_len * 10000.0) / (double)raw_len;
    *out_ratio_bps = __builtin_wasm_trunc_saturate_s_i32_f64(ratio);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)stored_crc);
    h = glorp_fnv1a64_u64(h, (uint64_t)prod_id);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)prod_epoch);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)base_seq);

    size_t pos = 0;
    int32_t last_seen_off = -1;
    for (int32_t i = 0; i < rec_count; i++) {
        int64_t rlen = 0;
        if (!read_varint64(raw_recs, raw_len, &pos, &rlen) || rlen <= 0 || pos + (size_t)rlen > raw_len) {
            return 0;
        }
        size_t rec_end = pos + (size_t)rlen;
        uint8_t rattr = raw_recs[pos++];
        if (rattr != 0) return 0;

        int64_t ts_delta = 0, off_delta = 0, klen = 0, vlen = 0, hcnt = 0;
        if (!read_varint64(raw_recs, rec_end, &pos, &ts_delta)) return 0;
        if (!read_varint64(raw_recs, rec_end, &pos, &off_delta)) return 0;
        if (off_delta != (int64_t)i || base_ts + ts_delta > max_ts) return 0;
        last_seen_off = (int32_t)off_delta;

        if (!read_varint64(raw_recs, rec_end, &pos, &klen)) return 0;
        if (klen > 0) {
            if (pos + (size_t)klen > rec_end) return 0;
            h = glorp_fnv1a64_bytes(h, raw_recs + pos, (size_t)klen);
            pos += (size_t)klen;
        }
        if (!read_varint64(raw_recs, rec_end, &pos, &vlen)) return 0;
        if (vlen > 0) {
            if (pos + (size_t)vlen > rec_end) return 0;
            h = glorp_fnv1a64_bytes(h, raw_recs + pos, (size_t)vlen);
            pos += (size_t)vlen;
        }
        if (!read_varint64(raw_recs, rec_end, &pos, &hcnt) || hcnt < 0) return 0;
        for (int64_t j = 0; j < hcnt; j++) {
            int64_t hklen = 0, hvlen = 0;
            if (!read_varint64(raw_recs, rec_end, &pos, &hklen) || hklen < 0 || pos + (size_t)hklen > rec_end) return 0;
            h = glorp_fnv1a64_bytes(h, raw_recs + pos, (size_t)hklen);
            pos += (size_t)hklen;
            if (!read_varint64(raw_recs, rec_end, &pos, &hvlen) || hvlen < 0 || pos + (size_t)hvlen > rec_end) return 0;
            h = glorp_fnv1a64_bytes(h, raw_recs + pos, (size_t)hvlen);
            pos += (size_t)hvlen;
        }
        if (pos != rec_end) return 0;
    }
    if (pos != raw_len || last_seen_off != last_off_delta) return 0;

    *out_hash = h;
    *out_records = rec_count;
    return 1;
}
