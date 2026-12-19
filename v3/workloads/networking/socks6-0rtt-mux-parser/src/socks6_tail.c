#include <stdint.h>
#include <stddef.h>
#include "xxhash.h"

/*
 * Tail-call option TLV walker and early-data frame multiplexer for SOCKS6.
 * Uses Clang [[clang::musttail]] / __attribute__((musttail)) so Wasm 3.0
 * emits genuine `return_call` instructions across option chains.
 */

typedef struct Socks6ParseCtx {
    const uint8_t *buf;
    uint32_t end_off;
    uint64_t digest;
    uint64_t session_key;
    uint32_t opt_count;
    uint32_t stack_opts;
    uint32_t idem_token;
    uint32_t idem_window_base;
    uint32_t idem_window_size;
    uint8_t  has_idem_req;
    uint8_t  has_idem_exp;
    uint8_t  has_sess_req;
    uint8_t  has_sess_id;
    int32_t  err_code;
} Socks6ParseCtx;

__attribute__((noinline))
static int32_t walk_tlv_done(Socks6ParseCtx *ctx, uint32_t pos) {
    (void)pos;
    return ctx->err_code;
}

__attribute__((noinline))
static int32_t walk_tlv_step(Socks6ParseCtx *ctx, uint32_t pos) {
    if (pos >= ctx->end_off) {
        __attribute__((musttail)) return walk_tlv_done(ctx, pos);
    }
    if (pos + 4u > ctx->end_off) {
        ctx->err_code = -1;
        __attribute__((musttail)) return walk_tlv_done(ctx, pos);
    }
    const uint8_t *p = ctx->buf + pos;
    uint16_t kind = (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
    uint16_t opt_len = (uint16_t)(((uint16_t)p[2] << 8) | p[3]);
    /* SOCKS6 options are padded to 4-byte boundaries; minimum length is 4 */
    uint32_t padded = ((uint32_t)opt_len + 3u) & ~3u;
    if (opt_len < 4u || pos + padded > ctx->end_off) {
        ctx->err_code = -2;
        __attribute__((musttail)) return walk_tlv_done(ctx, pos);
    }

    uint16_t kind_only = kind & 0x7FFFu;
    ctx->opt_count++;
    ctx->digest = XXH64(p, opt_len, ctx->digest ^ ((uint64_t)kind << 16));

    switch (kind_only) {
        case 1: /* Stack option */
            ctx->stack_opts++;
            break;
        case 2: /* Authentication Methods */
        case 3: /* Authentication Data */
            break;
        case 4: /* Session Request */
            ctx->has_sess_req = 1;
            break;
        case 5: /* Session ID */
            ctx->has_sess_id = 1;
            if (opt_len >= 12u) {
                ctx->session_key ^= XXH64(p + 4, opt_len - 4u, 0x534F434B5336ULL);
            }
            break;
        case 8: /* Idempotency Request */
            ctx->has_idem_req = 1;
            break;
        case 9: /* Idempotency Expenditure */
            if (opt_len >= 8u) {
                ctx->has_idem_exp = 1;
                ctx->idem_token = ((uint32_t)p[4] << 24) | ((uint32_t)p[5] << 16) |
                                  ((uint32_t)p[6] << 8) | (uint32_t)p[7];
            }
            break;
        case 10: /* Idempotency Window */
            if (opt_len >= 12u) {
                ctx->idem_window_base = ((uint32_t)p[4] << 24) | ((uint32_t)p[5] << 16) |
                                        ((uint32_t)p[6] << 8) | (uint32_t)p[7];
                ctx->idem_window_size = ((uint32_t)p[8] << 24) | ((uint32_t)p[9] << 16) |
                                        ((uint32_t)p[10] << 8) | (uint32_t)p[11];
            }
            break;
        default:
            /* Unknown option with Must-Understand bit (0x8000) fails */
            if ((kind & 0x8000u) != 0u) {
                ctx->err_code = -3;
                __attribute__((musttail)) return walk_tlv_done(ctx, pos);
            }
            break;
    }

    __attribute__((musttail)) return walk_tlv_step(ctx, pos + padded);
}

int32_t socks6_walk_options_tail(Socks6ParseCtx *ctx, uint32_t start_off) {
    return walk_tlv_step(ctx, start_off);
}
