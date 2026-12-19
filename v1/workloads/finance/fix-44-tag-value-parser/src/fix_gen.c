#include "fix44.h"

typedef struct {
    uint8_t *buf;
    size_t   cap;
    size_t   len;
} FixWriter;

static void w_char(FixWriter *w, uint8_t c) {
    if (w->len < w->cap) w->buf[w->len++] = c;
}

static void w_str(FixWriter *w, const char *s) {
    while (*s) w_char(w, (uint8_t)(*s++));
}

static void w_u32(FixWriter *w, uint32_t v) {
    char tmp[16];
    size_t n = 0;
    if (v == 0) {
        w_char(w, '0');
        return;
    }
    while (v > 0) {
        tmp[n++] = (char)('0' + (v % 10u));
        v /= 10u;
    }
    while (n > 0) w_char(w, (uint8_t)tmp[--n]);
}

static void w_tag_str(FixWriter *w, uint32_t tag, const char *val) {
    w_u32(w, tag);
    w_char(w, '=');
    w_str(w, val);
    w_char(w, FIX_SOH);
}

static void w_tag_u32(FixWriter *w, uint32_t tag, uint32_t val) {
    w_u32(w, tag);
    w_char(w, '=');
    w_u32(w, val);
    w_char(w, FIX_SOH);
}

static void w_tag_fp(FixWriter *w, uint32_t tag, uint32_t whole, uint32_t frac, uint32_t frac_digits) {
    w_u32(w, tag);
    w_char(w, '=');
    w_u32(w, whole);
    w_char(w, '.');
    char fbuf[8];
    for (uint32_t i = frac_digits; i > 0; i--) {
        fbuf[i - 1] = (char)('0' + (frac % 10u));
        frac /= 10u;
    }
    for (uint32_t i = 0; i < frac_digits; i++) w_char(w, (uint8_t)fbuf[i]);
    w_char(w, FIX_SOH);
}

static size_t finalize_frame(uint8_t *dst, size_t cap, const uint8_t *body, size_t body_len) {
    FixWriter w = { dst, cap, 0 };
    w_tag_str(&w, 8, "FIX.4.4");
    w_tag_u32(&w, 9, (uint32_t)body_len);
    for (size_t i = 0; i < body_len; i++) w_char(&w, body[i]);

    uint32_t sum = 0;
    for (size_t i = 0; i < w.len; i++) sum += w.buf[i];
    sum &= 0xFFu;

    w_str(&w, "10=");
    w_char(&w, (uint8_t)('0' + (sum / 100u)));
    w_char(&w, (uint8_t)('0' + ((sum / 10u) % 10u)));
    w_char(&w, (uint8_t)('0' + (sum % 10u)));
    w_char(&w, FIX_SOH);
    return w.len;
}

static const char *SYMS[6] = { "AAPL", "MSFT", "NVDA", "EUR/USD", "ESZ6", "BTC-USD" };

static void write_std_header(FixWriter *bw, const char *msg_type, uint32_t seq) {
    w_tag_str(bw, 35, msg_type);
    w_tag_str(bw, 49, "GLORP_OMS");
    w_tag_str(bw, 56, "ECN_MATCH");
    w_tag_u32(bw, 34, seq);
    w_tag_str(bw, 52, "20261218-16:30:00.125");
}

static void write_parties_block(FixWriter *bw, uint32_t count, uint64_t seed) {
    w_tag_u32(bw, 453, count);
    for (uint32_t i = 0; i < count; i++) {
        w_tag_u32(bw, 448, 1000u + ((uint32_t)(seed + i * 17u) % 9000u));
        w_tag_str(bw, 447, "D");
        w_tag_u32(bw, 452, (i == 0) ? 1u : (i == 1 ? 12u : 17u));
        if ((i & 1u) == 0) {
            w_tag_u32(bw, 802, 2);
            w_tag_u32(bw, 523, 50u + i);
            w_tag_u32(bw, 803, 4);
            w_tag_u32(bw, 523, 80u + i);
            w_tag_u32(bw, 803, 9);
        }
    }
}

size_t fix_build_new_order(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed) {
    uint8_t body[1024];
    FixWriter bw = { body, sizeof(body), 0 };
    write_std_header(&bw, "D", seq);
    w_tag_u32(&bw, 11, 700000u + seq);
    write_parties_block(&bw, 2, seed);
    w_tag_str(&bw, 55, SYMS[seed % 6]);
    w_tag_str(&bw, 54, (seed & 1) ? "1" : "2");
    w_tag_str(&bw, 60, "20261218-16:30:00.125");
    w_tag_fp(&bw, 38, 100u + (uint32_t)(seed % 900u), (uint32_t)((seed * 25u) % 100u), 2);
    w_tag_str(&bw, 40, "2");
    w_tag_fp(&bw, 44, 150u + (uint32_t)(seed % 250u), (uint32_t)((seed * 37u) % 10000u), 4);
    w_tag_str(&bw, 59, "0");
    return finalize_frame(dst, cap, body, bw.len);
}

size_t fix_build_exec_report(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed) {
    uint8_t body[1024];
    FixWriter bw = { body, sizeof(body), 0 };
    write_std_header(&bw, "8", seq);
    w_tag_u32(&bw, 37, 900000u + seq);
    w_tag_u32(&bw, 17, 300000u + seq * 3u);
    w_tag_str(&bw, 150, "F");
    w_tag_str(&bw, 39, "2");
    write_parties_block(&bw, 3, seed ^ 0x55AAULL);
    w_tag_str(&bw, 55, SYMS[(seed + 2) % 6]);
    w_tag_str(&bw, 54, (seed & 2) ? "1" : "2");
    w_tag_fp(&bw, 32, 50u + (uint32_t)(seed % 400u), 5000, 4);
    w_tag_fp(&bw, 31, 180u + (uint32_t)(seed % 120u), (uint32_t)((seed * 19u) % 10000u), 4);
    w_tag_fp(&bw, 14, 250u + (uint32_t)(seed % 500u), 5000, 4);
    w_tag_fp(&bw, 6, 180u + (uint32_t)(seed % 120u), 1250, 4);
    return finalize_frame(dst, cap, body, bw.len);
}

size_t fix_build_md_snapshot(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed) {
    uint8_t body[1536];
    FixWriter bw = { body, sizeof(body), 0 };
    write_std_header(&bw, "W", seq);
    w_tag_u32(&bw, 262, 4000u + seq);
    w_tag_str(&bw, 55, SYMS[(seed + 3) % 6]);
    uint32_t levels = 4u + (uint32_t)(seed % 5u);
    w_tag_u32(&bw, 268, levels * 2u);
    for (uint32_t l = 0; l < levels; l++) {
        // Bid level
        w_tag_str(&bw, 269, "0");
        w_tag_fp(&bw, 270, 100u + (uint32_t)(seed % 40u) - l, 2500u + l * 100u, 4);
        w_tag_fp(&bw, 271, 10u + l * 5u, 0, 2);
        w_tag_u32(&bw, 290, l + 1u);
        // Offer level
        w_tag_str(&bw, 269, "1");
        w_tag_fp(&bw, 270, 101u + (uint32_t)(seed % 40u) + l, 7500u + l * 100u, 4);
        w_tag_fp(&bw, 271, 12u + l * 4u, 0, 2);
        w_tag_u32(&bw, 290, l + 1u);
    }
    return finalize_frame(dst, cap, body, bw.len);
}

size_t fix_build_trade_capture(uint8_t *dst, size_t cap, uint32_t seq, uint64_t seed) {
    uint8_t body[1024];
    FixWriter bw = { body, sizeof(body), 0 };
    write_std_header(&bw, "AE", seq);
    w_tag_u32(&bw, 571, 880000u + seq);
    w_tag_str(&bw, 55, SYMS[(seed + 5) % 6]);
    w_tag_fp(&bw, 32, 200u + (uint32_t)(seed % 300u), 0, 2);
    w_tag_fp(&bw, 31, 412u + (uint32_t)(seed % 80u), (uint32_t)((seed * 41u) % 10000u), 4);
    write_parties_block(&bw, 2, seed + 99);
    return finalize_frame(dst, cap, body, bw.len);
}
