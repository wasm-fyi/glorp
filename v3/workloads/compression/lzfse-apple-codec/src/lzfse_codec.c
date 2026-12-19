#include "lzfse.h"

static inline void put_u32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xFFu);
    p[1] = (uint8_t)((v >> 8) & 0xFFu);
    p[2] = (uint8_t)((v >> 16) & 0xFFu);
    p[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline uint32_t get_u32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

uint32_t lzfse_encode_blocks(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap) {
    uint32_t out = 0;
    uint32_t pos = 0;
    uint32_t blk_idx = 0;

    while (pos < src_len) {
        uint32_t chunk = src_len - pos;
        /* Alternate block sizing to exercise bvx2 (FSE), bvxn (LZVN), and bvx- (raw fallback) */
        if ((blk_idx & 1u) == 0u) {
            if (chunk > 2048u) chunk = 2048u;
        } else {
            if (chunk > 1024u) chunk = 1024u;
        }

        if ((blk_idx & 1u) == 0u && chunk >= 256u) {
            /* Encode bvx2 block (FSE literals + FSE LMD) */
            uint8_t *lits = (uint8_t *)glorp_malloc(chunk + 16u);
            LzfseLmd *lmds = (LzfseLmd *)glorp_malloc((chunk + 16u) * sizeof(LzfseLmd));
            uint32_t n_lits = 0, n_lmds = 0;
            lzfse_lz77_match(src + pos, chunk, lits, &n_lits, lmds, &n_lmds);

            uint8_t *lit_enc = (uint8_t *)glorp_malloc(chunk * 2u + 512u);
            uint8_t *lmd_enc = (uint8_t *)glorp_malloc(chunk * 2u + 512u);
            uint32_t lit_bytes = fse_encode_literals_4way(lits, n_lits, lit_enc);
            uint32_t lmd_bytes = fse_encode_lmd_stream(lmds, n_lmds, lmd_enc);
            uint32_t total_blk = 24u + lit_bytes + lmd_bytes;

            if (total_blk < chunk + 8u && out + total_blk + 8u <= dst_cap) {
                put_u32(dst + out, LZFSE_MAGIC_BVX2);
                put_u32(dst + out + 4u, chunk);
                put_u32(dst + out + 8u, n_lits);
                put_u32(dst + out + 12u, n_lmds);
                put_u32(dst + out + 16u, lit_bytes);
                put_u32(dst + out + 20u, lmd_bytes);
                memcpy(dst + out + 24u, lit_enc, lit_bytes);
                memcpy(dst + out + 24u + lit_bytes, lmd_enc, lmd_bytes);
                out += total_blk;
                pos += chunk;
                blk_idx++;
                continue;
            }
        } else {
            /* Try LZVN (bvxn) block */
            uint8_t *lzvn_buf = (uint8_t *)glorp_malloc(chunk + 256u);
            uint32_t lzvn_len = lzvn_encode(src + pos, chunk, lzvn_buf, chunk + 256u);
            if (lzvn_len > 0u && lzvn_len + 12u < chunk + 8u && out + lzvn_len + 16u <= dst_cap) {
                put_u32(dst + out, LZFSE_MAGIC_BVXN);
                put_u32(dst + out + 4u, chunk);
                put_u32(dst + out + 8u, lzvn_len);
                memcpy(dst + out + 12u, lzvn_buf, lzvn_len);
                out += 12u + lzvn_len;
                pos += chunk;
                blk_idx++;
                continue;
            }
        }

        /* Fallback to raw uncompressed block (bvx-) */
        if (out + 8u + chunk + 4u > dst_cap) return 0u;
        put_u32(dst + out, LZFSE_MAGIC_BVXR);
        put_u32(dst + out + 4u, chunk);
        memcpy(dst + out + 8u, src + pos, chunk);
        out += 8u + chunk;
        pos += chunk;
        blk_idx++;
    }

    if (out + 4u > dst_cap) return 0u;
    put_u32(dst + out, LZFSE_MAGIC_EOS);
    out += 4u;
    return out;
}

typedef struct {
    const uint8_t *src;
    uint32_t src_len;
    uint32_t in_pos;
    uint8_t *dst;
    uint32_t dst_cap;
    uint32_t out_pos;
    uint32_t err;
} LzfseDecCtx;

__attribute__((noinline)) static uint32_t decode_dispatch(LzfseDecCtx *ctx);
__attribute__((noinline)) static uint32_t decode_bvx2(LzfseDecCtx *ctx);
__attribute__((noinline)) static uint32_t decode_bvxn(LzfseDecCtx *ctx);
__attribute__((noinline)) static uint32_t decode_bvxr(LzfseDecCtx *ctx);

__attribute__((noinline)) static uint32_t decode_bvx2(LzfseDecCtx *ctx) {
    if (ctx->in_pos + 20u > ctx->src_len) { ctx->err = 1u; return 0u; }
    uint32_t n_raw = get_u32(ctx->src + ctx->in_pos);
    uint32_t n_lits = get_u32(ctx->src + ctx->in_pos + 4u);
    uint32_t n_lmds = get_u32(ctx->src + ctx->in_pos + 8u);
    uint32_t lit_bytes = get_u32(ctx->src + ctx->in_pos + 12u);
    uint32_t lmd_bytes = get_u32(ctx->src + ctx->in_pos + 16u);
    ctx->in_pos += 20u;

    if (ctx->in_pos + lit_bytes + lmd_bytes > ctx->src_len || ctx->out_pos + n_raw > ctx->dst_cap) {
        ctx->err = 2u;
        return 0u;
    }

    uint8_t *lits = (uint8_t *)glorp_malloc(n_lits + 16u);
    LzfseLmd *lmds = (LzfseLmd *)glorp_malloc((n_lmds + 4u) * sizeof(LzfseLmd));
    fse_decode_literals_4way(ctx->src + ctx->in_pos, lit_bytes, lits, n_lits);
    ctx->in_pos += lit_bytes;
    fse_decode_lmd_stream(ctx->src + ctx->in_pos, lmd_bytes, lmds, n_lmds);
    ctx->in_pos += lmd_bytes;

    uint32_t l_idx = 0;
    for (uint32_t i = 0; i < n_lmds; i++) {
        uint16_t l = lmds[i].l;
        uint16_t m = lmds[i].m;
        uint32_t d = lmds[i].d;
        if (l > 0u) {
            memcpy(ctx->dst + ctx->out_pos, lits + l_idx, l);
            l_idx += l;
            ctx->out_pos += l;
        }
        for (uint32_t k = 0; k < m; k++) {
            ctx->dst[ctx->out_pos] = ctx->dst[ctx->out_pos - d];
            ctx->out_pos++;
        }
    }

    __attribute__((musttail)) return decode_dispatch(ctx);
}

__attribute__((noinline)) static uint32_t decode_bvxn(LzfseDecCtx *ctx) {
    if (ctx->in_pos + 8u > ctx->src_len) { ctx->err = 3u; return 0u; }
    uint32_t n_raw = get_u32(ctx->src + ctx->in_pos);
    uint32_t n_comp = get_u32(ctx->src + ctx->in_pos + 4u);
    ctx->in_pos += 8u;
    if (ctx->in_pos + n_comp > ctx->src_len || ctx->out_pos + n_raw > ctx->dst_cap) {
        ctx->err = 4u;
        return 0u;
    }
    uint32_t dec = lzvn_decode(ctx->src + ctx->in_pos, n_comp, ctx->dst + ctx->out_pos, n_raw);
    if (dec != n_raw) { ctx->err = 5u; return 0u; }
    ctx->in_pos += n_comp;
    ctx->out_pos += dec;

    __attribute__((musttail)) return decode_dispatch(ctx);
}

__attribute__((noinline)) static uint32_t decode_bvxr(LzfseDecCtx *ctx) {
    if (ctx->in_pos + 4u > ctx->src_len) { ctx->err = 6u; return 0u; }
    uint32_t n_raw = get_u32(ctx->src + ctx->in_pos);
    ctx->in_pos += 4u;
    if (ctx->in_pos + n_raw > ctx->src_len || ctx->out_pos + n_raw > ctx->dst_cap) {
        ctx->err = 7u;
        return 0u;
    }
    memcpy(ctx->dst + ctx->out_pos, ctx->src + ctx->in_pos, n_raw);
    ctx->in_pos += n_raw;
    ctx->out_pos += n_raw;

    __attribute__((musttail)) return decode_dispatch(ctx);
}

__attribute__((noinline)) static uint32_t decode_dispatch(LzfseDecCtx *ctx) {
    if (ctx->in_pos + 4u > ctx->src_len) { ctx->err = 8u; return 0u; }
    uint32_t magic = get_u32(ctx->src + ctx->in_pos);
    ctx->in_pos += 4u;
    if (magic == LZFSE_MAGIC_EOS) {
        return ctx->out_pos;
    } else if (magic == LZFSE_MAGIC_BVX2) {
        __attribute__((musttail)) return decode_bvx2(ctx);
    } else if (magic == LZFSE_MAGIC_BVXN) {
        __attribute__((musttail)) return decode_bvxn(ctx);
    } else if (magic == LZFSE_MAGIC_BVXR) {
        __attribute__((musttail)) return decode_bvxr(ctx);
    }
    ctx->err = 9u;
    return 0u;
}

uint32_t lzfse_decode_blocks(const uint8_t *src, uint32_t src_len, uint8_t *dst, uint32_t dst_cap) {
    LzfseDecCtx ctx;
    ctx.src = src;
    ctx.src_len = src_len;
    ctx.in_pos = 0;
    ctx.dst = dst;
    ctx.dst_cap = dst_cap;
    ctx.out_pos = 0;
    ctx.err = 0;
    uint32_t out = decode_dispatch(&ctx);
    return (ctx.err == 0u) ? out : 0u;
}
