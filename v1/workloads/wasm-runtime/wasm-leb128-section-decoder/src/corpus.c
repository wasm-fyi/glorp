#include "corpus.h"
#include "leb128.h"
#include "glorp_shim.h"
#include <string.h>

void wbuf_init(WasmBuf *b, uint8_t *storage, size_t cap) {
    b->buf = storage;
    b->len = 0;
    b->cap = cap;
}

void wbuf_push_u8(WasmBuf *b, uint8_t v) {
    if (b->len < b->cap) b->buf[b->len++] = v;
}

void wbuf_push_bytes(WasmBuf *b, const uint8_t *src, size_t n) {
    for (size_t i = 0; i < n && b->len < b->cap; i++) {
        b->buf[b->len++] = src[i];
    }
}

void wbuf_push_u32_leb(WasmBuf *b, uint32_t v) {
    uint8_t tmp[8];
    size_t n = leb_write_u32(tmp, v);
    wbuf_push_bytes(b, tmp, n);
}

void wbuf_push_u32_leb_padded(WasmBuf *b, uint32_t v, size_t width) {
    uint8_t tmp[8];
    size_t n = leb_write_u32_padded(tmp, v, width);
    wbuf_push_bytes(b, tmp, n);
}

void wbuf_push_s32_leb(WasmBuf *b, int32_t v) {
    uint8_t tmp[8];
    size_t n = leb_write_s32(tmp, v);
    wbuf_push_bytes(b, tmp, n);
}

void wbuf_push_s64_leb(WasmBuf *b, int64_t v) {
    uint8_t tmp[12];
    size_t n = leb_write_s64(tmp, v);
    wbuf_push_bytes(b, tmp, n);
}

void wbuf_push_name(WasmBuf *b, const char *s) {
    size_t n = strlen(s);
    wbuf_push_u32_leb(b, (uint32_t)n);
    wbuf_push_bytes(b, (const uint8_t *)s, n);
}

void wbuf_push_section(WasmBuf *b, uint8_t id, const uint8_t *payload, size_t plen, size_t leb_width) {
    wbuf_push_u8(b, id);
    if (leb_width > 0) {
        wbuf_push_u32_leb_padded(b, (uint32_t)plen, leb_width);
    } else {
        wbuf_push_u32_leb(b, (uint32_t)plen);
    }
    wbuf_push_bytes(b, payload, plen);
}

static void push_header(WasmBuf *b) {
    static const uint8_t hdr[8] = {0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00};
    wbuf_push_bytes(b, hdr, 8);
}

size_t build_valid_module_fib(uint8_t *out, size_t cap) {
    WasmBuf m;
    wbuf_init(&m, out, cap);
    push_header(&m);

    uint8_t tmp[512];
    WasmBuf s;

    /* Type section: (i32) -> i32 */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u8(&s, 0x60);
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u8(&s, 0x7f);
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u8(&s, 0x7f);
    wbuf_push_section(&m, 1, s.buf, s.len, 0);

    /* Function section: [0] */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u32_leb(&s, 0);
    wbuf_push_section(&m, 3, s.buf, s.len, 0);

    /* Export section: "fib" -> func 0 */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_name(&s, "fib");
    wbuf_push_u8(&s, 0x00);
    wbuf_push_u32_leb(&s, 0);
    wbuf_push_section(&m, 7, s.buf, s.len, 0);

    /* Code section: iterative fib */
    uint8_t body[64];
    WasmBuf b;
    wbuf_init(&b, body, sizeof(body));
    wbuf_push_u32_leb(&b, 1);
    wbuf_push_u32_leb(&b, 3);
    wbuf_push_u8(&b, 0x7f);
    static const uint8_t code_ops[] = {
        0x41, 0x00, 0x21, 0x01,
        0x41, 0x01, 0x21, 0x02,
        0x02, 0x40,
          0x03, 0x40,
            0x20, 0x00, 0x45, 0x0d, 0x01,
            0x20, 0x01, 0x20, 0x02, 0x6a, 0x21, 0x03,
            0x20, 0x02, 0x21, 0x01,
            0x20, 0x03, 0x21, 0x02,
            0x20, 0x00, 0x41, 0x01, 0x6b, 0x21, 0x00,
            0x0c, 0x00,
          0x0b,
        0x0b,
        0x20, 0x01, 0x0b
    };
    wbuf_push_bytes(&b, code_ops, sizeof(code_ops));

    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u32_leb(&s, (uint32_t)b.len);
    wbuf_push_bytes(&s, b.buf, b.len);
    wbuf_push_section(&m, 10, s.buf, s.len, 0);

    return m.len;
}

/* Exercises all 12 section IDs (Custom + Type..Data) in strict order */
size_t build_valid_module_full_sections(uint8_t *out, size_t cap) {
    WasmBuf m;
    wbuf_init(&m, out, cap);
    push_header(&m);

    uint8_t tmp[512];
    WasmBuf s;

    /* 0: Custom "producers" */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_name(&s, "producers");
    wbuf_push_u8(&s, 1);
    wbuf_push_name(&s, "glorp");
    wbuf_push_section(&m, 0, s.buf, s.len, 0);

    /* 1: Type: 0=(i32,i32)->i32, 1=()->void */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 2);
    wbuf_push_u8(&s, 0x60); wbuf_push_u32_leb(&s, 2); wbuf_push_u8(&s, 0x7f); wbuf_push_u8(&s, 0x7f); wbuf_push_u32_leb(&s, 1); wbuf_push_u8(&s, 0x7f);
    wbuf_push_u8(&s, 0x60); wbuf_push_u32_leb(&s, 0); wbuf_push_u32_leb(&s, 0);
    wbuf_push_section(&m, 1, s.buf, s.len, 0);

    /* 2: Import: env.log (func 1), env.g0 (i32 const global) */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 2);
    wbuf_push_name(&s, "env"); wbuf_push_name(&s, "log"); wbuf_push_u8(&s, 0x00); wbuf_push_u32_leb(&s, 1);
    wbuf_push_name(&s, "env"); wbuf_push_name(&s, "g0"); wbuf_push_u8(&s, 0x03); wbuf_push_u8(&s, 0x7f); wbuf_push_u8(&s, 0x00);
    wbuf_push_section(&m, 2, s.buf, s.len, 0);

    /* 3: Function: 2 local funcs (types 0, 1) */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 2);
    wbuf_push_u32_leb(&s, 0);
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_section(&m, 3, s.buf, s.len, 0);

    /* 4: Table: 1 funcref min=2 max=8 */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u8(&s, 0x70); wbuf_push_u8(&s, 0x01); wbuf_push_u32_leb(&s, 2); wbuf_push_u32_leb(&s, 8);
    wbuf_push_section(&m, 4, s.buf, s.len, 0);

    /* 5: Memory: 1..4 pages */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u8(&s, 0x01); wbuf_push_u32_leb(&s, 1); wbuf_push_u32_leb(&s, 4);
    wbuf_push_section(&m, 5, s.buf, s.len, 0);

    /* 6: Global: mut i64 = -123456789, imm i32 = global.get 0 */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 2);
    wbuf_push_u8(&s, 0x7e); wbuf_push_u8(&s, 0x01); wbuf_push_u8(&s, 0x42); wbuf_push_s64_leb(&s, -123456789LL); wbuf_push_u8(&s, 0x0b);
    wbuf_push_u8(&s, 0x7f); wbuf_push_u8(&s, 0x00); wbuf_push_u8(&s, 0x23); wbuf_push_u32_leb(&s, 0); wbuf_push_u8(&s, 0x0b);
    wbuf_push_section(&m, 6, s.buf, s.len, 0);

    /* 7: Export: "mem", "run", "tbl" */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 3);
    wbuf_push_name(&s, "mem"); wbuf_push_u8(&s, 0x02); wbuf_push_u32_leb(&s, 0);
    wbuf_push_name(&s, "run"); wbuf_push_u8(&s, 0x00); wbuf_push_u32_leb(&s, 1);
    wbuf_push_name(&s, "tbl"); wbuf_push_u8(&s, 0x01); wbuf_push_u32_leb(&s, 0);
    wbuf_push_section(&m, 7, s.buf, s.len, 0);

    /* 8: Start: func 2 */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 2);
    wbuf_push_section(&m, 8, s.buf, s.len, 0);

    /* 9: Element: table 0, offset 0, [func 1, func 2] */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u32_leb(&s, 0);
    wbuf_push_u8(&s, 0x41); wbuf_push_s32_leb(&s, 0); wbuf_push_u8(&s, 0x0b);
    wbuf_push_u32_leb(&s, 2); wbuf_push_u32_leb(&s, 1); wbuf_push_u32_leb(&s, 2);
    wbuf_push_section(&m, 9, s.buf, s.len, 0);

    /* 10: Code: 2 bodies */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 2);
    /* Body 0: local.get 0, local.get 1, call_indirect 0, end */
    static const uint8_t b0[] = {0x00, 0x20, 0x00, 0x20, 0x01, 0x6a, 0x20, 0x00, 0x11, 0x00, 0x00, 0x1a, 0x0b};
    wbuf_push_u32_leb(&s, sizeof(b0));
    wbuf_push_bytes(&s, b0, sizeof(b0));
    /* Body 1: call 0 (imported log), end */
    static const uint8_t b1[] = {0x00, 0x10, 0x00, 0x0b};
    wbuf_push_u32_leb(&s, sizeof(b1));
    wbuf_push_bytes(&s, b1, sizeof(b1));
    wbuf_push_section(&m, 10, s.buf, s.len, 0);

    /* 11: Data: mem 0, offset 16, "glorp-wasm1" */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u32_leb(&s, 0);
    wbuf_push_u8(&s, 0x41); wbuf_push_s32_leb(&s, 16); wbuf_push_u8(&s, 0x0b);
    wbuf_push_name(&s, "glorp-wasm1");
    wbuf_push_section(&m, 11, s.buf, s.len, 0);

    /* Trailing custom "name" section */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_name(&s, "name");
    wbuf_push_u8(&s, 0x00);
    wbuf_push_name(&s, "full_mod");
    wbuf_push_section(&m, 0, s.buf, s.len, 0);

    return m.len;
}

/* Uses valid 5-byte padded LEB128 section lengths and immediates */
size_t build_valid_module_padded_leb(uint8_t *out, size_t cap) {
    WasmBuf m;
    wbuf_init(&m, out, cap);
    push_header(&m);

    uint8_t tmp[256];
    WasmBuf s;

    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb_padded(&s, 1, 5);
    wbuf_push_u8(&s, 0x60);
    wbuf_push_u32_leb_padded(&s, 0, 3);
    wbuf_push_u32_leb_padded(&s, 1, 4);
    wbuf_push_u8(&s, 0x7e); /* i64 */
    wbuf_push_section(&m, 1, s.buf, s.len, 5);

    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb_padded(&s, 1, 5);
    wbuf_push_u32_leb_padded(&s, 0, 5);
    wbuf_push_section(&m, 3, s.buf, s.len, 5);

    uint8_t body[32];
    WasmBuf b;
    wbuf_init(&b, body, sizeof(body));
    wbuf_push_u32_leb_padded(&b, 0, 2);
    wbuf_push_u8(&b, 0x42);
    wbuf_push_s64_leb(&b, 0x123456789abcdef0LL);
    wbuf_push_u8(&b, 0x0b);

    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb_padded(&s, 1, 5);
    wbuf_push_u32_leb_padded(&s, (uint32_t)b.len, 5);
    wbuf_push_bytes(&s, b.buf, b.len);
    wbuf_push_section(&m, 10, s.buf, s.len, 5);

    return m.len;
}

size_t build_valid_module_nested_ctrl(uint8_t *out, size_t cap) {
    WasmBuf m;
    wbuf_init(&m, out, cap);
    push_header(&m);

    uint8_t tmp[512];
    WasmBuf s;

    /* Type: (i32) -> f64 */
    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u8(&s, 0x60);
    wbuf_push_u32_leb(&s, 1); wbuf_push_u8(&s, 0x7f);
    wbuf_push_u32_leb(&s, 1); wbuf_push_u8(&s, 0x7c);
    wbuf_push_section(&m, 1, s.buf, s.len, 0);

    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1); wbuf_push_u32_leb(&s, 0);
    wbuf_push_section(&m, 3, s.buf, s.len, 0);

    uint8_t body[128];
    WasmBuf b;
    wbuf_init(&b, body, sizeof(body));
    wbuf_push_u32_leb(&b, 0);
    /* block (i32->f64 wait: s33 blocktype 0), block 0x40, br_table 2 [0,1,1], end, end, f64.const 3.5, end */
    wbuf_push_u8(&b, 0x02); wbuf_push_u8(&b, 0x40);
    wbuf_push_u8(&b, 0x02); wbuf_push_u8(&b, 0x40);
    wbuf_push_u8(&b, 0x20); wbuf_push_u32_leb(&b, 0);
    wbuf_push_u8(&b, 0x0e); wbuf_push_u32_leb(&b, 2);
    wbuf_push_u32_leb(&b, 0); wbuf_push_u32_leb(&b, 1); wbuf_push_u32_leb(&b, 1);
    wbuf_push_u8(&b, 0x0b);
    wbuf_push_u8(&b, 0x0b);
    wbuf_push_u8(&b, 0x44);
    static const uint8_t f64_bytes[8] = {0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x0c, 0x40};
    wbuf_push_bytes(&b, f64_bytes, 8);
    wbuf_push_u8(&b, 0x0b);

    wbuf_init(&s, tmp, sizeof(tmp));
    wbuf_push_u32_leb(&s, 1);
    wbuf_push_u32_leb(&s, (uint32_t)b.len);
    wbuf_push_bytes(&s, b.buf, b.len);
    wbuf_push_section(&m, 10, s.buf, s.len, 0);

    return m.len;
}
