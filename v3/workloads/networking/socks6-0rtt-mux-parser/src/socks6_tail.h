#ifndef SOCKS6_TAIL_H
#define SOCKS6_TAIL_H

#include <stdint.h>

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

int32_t socks6_walk_options_tail(Socks6ParseCtx *ctx, uint32_t start_off);

#endif
