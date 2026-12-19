#include "engine.h"
#include "corpus.h"
#include "simd_hash.h"
#include "glorp_shim.h"

#include "zstd.h"

typedef struct {
    ZSTD_CCtx *cctx;
    ZSTD_DCtx *dctx;
    uint8_t *src_buf;
    uint8_t *cmp_buf;
    uint8_t *dec_buf;
    size_t buf_cap;
    uint64_t checksum;
    uint32_t errors;
} EngineState;

typedef void (*ZstdStageFn)(EngineState *st);

static void roundtrip_frame(EngineState *st, const uint8_t *src, size_t src_len,
                            int level, int strategy) {
    ZSTD_CCtx_reset(st->cctx, ZSTD_reset_session_and_parameters);
    ZSTD_CCtx_setParameter(st->cctx, ZSTD_c_compressionLevel, level);
    ZSTD_CCtx_setParameter(st->cctx, ZSTD_c_checksumFlag, 1);
    ZSTD_CCtx_setParameter(st->cctx, ZSTD_c_contentSizeFlag, 1);
    if (strategy > 0) {
        ZSTD_CCtx_setParameter(st->cctx, ZSTD_c_strategy, strategy);
    }

    size_t c_size = ZSTD_compress2(st->cctx, st->cmp_buf, st->buf_cap, src, src_len);
    if (ZSTD_isError(c_size)) {
        st->errors |= 0x1u;
        return;
    }

    unsigned long long hdr_size = ZSTD_getFrameContentSize(st->cmp_buf, c_size);
    size_t frame_cmp_size = ZSTD_findFrameCompressedSize(st->cmp_buf, c_size);
    if (hdr_size != (unsigned long long)src_len || frame_cmp_size != c_size) {
        st->errors |= 0x2u;
        return;
    }

    size_t d_size = ZSTD_decompressDCtx(st->dctx, st->dec_buf, st->buf_cap, st->cmp_buf, c_size);
    if (ZSTD_isError(d_size) || d_size != src_len) {
        st->errors |= 0x4u;
        return;
    }

    if (!simd_verify_equal(src, st->dec_buf, src_len)) {
        st->errors |= 0x8u;
        return;
    }

    st->checksum = glorp_fnv1a64_u64(st->checksum, (uint64_t)c_size);
    st->checksum = simd_mix_checksum(st->checksum, st->cmp_buf, c_size);
}

static void stage_json_multilevel(EngineState *st) {
    size_t len = corpus_build_json_logs(st->src_buf, st->buf_cap);
    SimdMatchStats ms = simd_hash_chain_analyze(st->src_buf, len);
    st->checksum = glorp_fnv1a64_u64(st->checksum, ms.hash_digest);
    st->checksum = glorp_fnv1a64_u64(st->checksum, ((uint64_t)ms.match_hits << 32) | ms.repeat_offset_hits);

    /* Fast (level 1), Default/DFast (level 3), Lazy (level 6), Optimal/FSE (level 10) */
    roundtrip_frame(st, st->src_buf, len, 1, ZSTD_fast);
    roundtrip_frame(st, st->src_buf, len, 3, ZSTD_dfast);
    roundtrip_frame(st, st->src_buf, len, 6, ZSTD_lazy);
    roundtrip_frame(st, st->src_buf, len, 10, ZSTD_btlazy2);
}

static void stage_source_streaming(EngineState *st) {
    size_t len = corpus_build_source_code(st->src_buf, st->buf_cap);
    SimdMatchStats ms = simd_hash_chain_analyze(st->src_buf, len);
    st->checksum = glorp_fnv1a64_u64(st->checksum, ms.hash_digest);
    st->checksum = glorp_fnv1a64_u64(st->checksum, ((uint64_t)ms.long_matches << 32) | ms.total_match_bytes);

    /* Multi-block streaming compression with explicit flushes (exercises FSE table reuse) */
    ZSTD_CCtx_reset(st->cctx, ZSTD_reset_session_and_parameters);
    ZSTD_CCtx_setParameter(st->cctx, ZSTD_c_compressionLevel, 5);
    ZSTD_CCtx_setParameter(st->cctx, ZSTD_c_checksumFlag, 1);

    size_t src_pos = 0;
    size_t cmp_pos = 0;
    const size_t chunk = 4093u;
    while (src_pos < len) {
        size_t take = len - src_pos;
        if (take > chunk) take = chunk;
        ZSTD_inBuffer in_b = { st->src_buf + src_pos, take, 0 };
        ZSTD_EndDirective mode = (src_pos + take >= len) ? ZSTD_e_end : ZSTD_e_flush;
        int finished = 0;
        while (!finished) {
            ZSTD_outBuffer out_b = { st->cmp_buf + cmp_pos, st->buf_cap - cmp_pos, 0 };
            size_t rem = ZSTD_compressStream2(st->cctx, &out_b, &in_b, mode);
            if (ZSTD_isError(rem)) {
                st->errors |= 0x10u;
                return;
            }
            cmp_pos += out_b.pos;
            finished = (mode == ZSTD_e_end) ? (rem == 0) : (in_b.pos == in_b.size && rem == 0);
        }
        src_pos += take;
    }

    /* Streaming decompression with irregular input chunks */
    ZSTD_DCtx_reset(st->dctx, ZSTD_reset_session_and_parameters);
    size_t in_pos = 0;
    size_t dec_pos = 0;
    const size_t dchunk = 1373u;
    while (in_pos < cmp_pos) {
        size_t take = cmp_pos - in_pos;
        if (take > dchunk) take = dchunk;
        ZSTD_inBuffer in_b = { st->cmp_buf + in_pos, take, 0 };
        while (in_b.pos < in_b.size) {
            ZSTD_outBuffer out_b = { st->dec_buf + dec_pos, st->buf_cap - dec_pos, 0 };
            size_t ret = ZSTD_decompressStream(st->dctx, &out_b, &in_b);
            if (ZSTD_isError(ret)) {
                st->errors |= 0x20u;
                return;
            }
            dec_pos += out_b.pos;
        }
        in_pos += take;
    }

    if (dec_pos != len || !simd_verify_equal(st->src_buf, st->dec_buf, len)) {
        st->errors |= 0x40u;
        return;
    }

    st->checksum = glorp_fnv1a64_u64(st->checksum, (uint64_t)cmp_pos);
    st->checksum = simd_mix_checksum(st->checksum, st->cmp_buf, cmp_pos);
}

static void stage_columnar_btopt(EngineState *st) {
    size_t len = corpus_build_columnar_metrics(st->src_buf, st->buf_cap);
    SimdMatchStats ms = simd_hash_chain_analyze(st->src_buf, len);
    st->checksum = glorp_fnv1a64_u64(st->checksum, ms.hash_digest);

    /* Greedy and BTOpt (triggers optimal parser + Huffman + FSE sequence tables) */
    roundtrip_frame(st, st->src_buf, len, 4, ZSTD_greedy);
    roundtrip_frame(st, st->src_buf, len, 13, ZSTD_btopt);
}

static void stage_dictionary_rpc(EngineState *st) {
    uint8_t *dict_buf = (uint8_t *)glorp_malloc(16384u);
    if (!dict_buf) {
        st->errors |= 0x80u;
        return;
    }
    size_t dict_len = corpus_build_rpc_dict(dict_buf, 16384u);

    ZSTD_CDict *cdict = ZSTD_createCDict(dict_buf, dict_len, 7);
    ZSTD_DDict *ddict = ZSTD_createDDict(dict_buf, dict_len);
    if (!cdict || !ddict) {
        st->errors |= 0x100u;
        if (cdict) ZSTD_freeCDict(cdict);
        if (ddict) ZSTD_freeDDict(ddict);
        glorp_free(dict_buf);
        return;
    }

    for (uint32_t m = 0; m < 64u; m++) {
        size_t mlen = corpus_build_rpc_message(st->src_buf, 1024u, m);
        size_t c_sz = ZSTD_compress_usingCDict(st->cctx, st->cmp_buf, st->buf_cap,
                                               st->src_buf, mlen, cdict);
        if (ZSTD_isError(c_sz)) {
            st->errors |= 0x200u;
            break;
        }
        size_t d_sz = ZSTD_decompress_usingDDict(st->dctx, st->dec_buf, st->buf_cap,
                                                 st->cmp_buf, c_sz, ddict);
        if (ZSTD_isError(d_sz) || d_sz != mlen || !simd_verify_equal(st->src_buf, st->dec_buf, mlen)) {
            st->errors |= 0x400u;
            break;
        }
        st->checksum = glorp_fnv1a64_u64(st->checksum, (uint64_t)c_sz);
        st->checksum = simd_mix_checksum(st->checksum, st->cmp_buf, c_sz);
    }

    ZSTD_freeCDict(cdict);
    ZSTD_freeDDict(ddict);
    glorp_free(dict_buf);
}

uint64_t run_zstd_frame_pipeline(void) {
    EngineState st;
    st.buf_cap = 96u * 1024u;
    st.cctx = ZSTD_createCCtx();
    st.dctx = ZSTD_createDCtx();
    st.src_buf = (uint8_t *)glorp_malloc(st.buf_cap);
    st.cmp_buf = (uint8_t *)glorp_malloc(st.buf_cap);
    st.dec_buf = (uint8_t *)glorp_malloc(st.buf_cap);
    st.checksum = glorp_fnv1a64_init();
    st.errors = 0;

    if (!st.cctx || !st.dctx || !st.src_buf || !st.cmp_buf || !st.dec_buf) {
        return 0xDEAD0001ULL;
    }

    /* Function-pointer pipeline dispatch table (exercises funcref indirect calls) */
    static const ZstdStageFn stages[] = {
        stage_json_multilevel,
        stage_source_streaming,
        stage_columnar_btopt,
        stage_dictionary_rpc
    };

    for (size_t i = 0; i < sizeof(stages) / sizeof(stages[0]); i++) {
        stages[i](&st);
        if (st.errors != 0) {
            return 0xDEAD0000ULL | (uint64_t)st.errors;
        }
    }

    ZSTD_freeCCtx(st.cctx);
    ZSTD_freeDCtx(st.dctx);
    glorp_free(st.src_buf);
    glorp_free(st.cmp_buf);
    glorp_free(st.dec_buf);

    return st.checksum;
}
