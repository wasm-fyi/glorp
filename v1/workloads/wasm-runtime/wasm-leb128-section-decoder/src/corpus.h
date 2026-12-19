#ifndef CORPUS_H
#define CORPUS_H

#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint8_t *buf;
    size_t len;
    size_t cap;
} WasmBuf;

void wbuf_init(WasmBuf *b, uint8_t *storage, size_t cap);
void wbuf_push_u8(WasmBuf *b, uint8_t v);
void wbuf_push_bytes(WasmBuf *b, const uint8_t *src, size_t n);
void wbuf_push_u32_leb(WasmBuf *b, uint32_t v);
void wbuf_push_u32_leb_padded(WasmBuf *b, uint32_t v, size_t width);
void wbuf_push_s32_leb(WasmBuf *b, int32_t v);
void wbuf_push_s64_leb(WasmBuf *b, int64_t v);
void wbuf_push_name(WasmBuf *b, const char *s);
void wbuf_push_section(WasmBuf *b, uint8_t id, const uint8_t *payload, size_t plen, size_t leb_width);

size_t build_valid_module_fib(uint8_t *out, size_t cap);
size_t build_valid_module_full_sections(uint8_t *out, size_t cap);
size_t build_valid_module_padded_leb(uint8_t *out, size_t cap);
size_t build_valid_module_nested_ctrl(uint8_t *out, size_t cap);

#endif
