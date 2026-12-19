#ifndef LEB128_H
#define LEB128_H

#include <stddef.h>
#include <stdint.h>

typedef enum {
    LEB_OK = 0,
    LEB_ERR_EOF = 1,
    LEB_ERR_TOO_LONG = 2,
    LEB_ERR_OVERFLOW_BITS = 3,
} LebStatus;

typedef struct {
    const uint8_t *data;
    size_t pos;
    size_t end;
    uint32_t padded_count;
} ByteCursor;

void cursor_init(ByteCursor *c, const uint8_t *data, size_t len);
LebStatus leb_read_u32(ByteCursor *c, uint32_t *out);
LebStatus leb_read_u64(ByteCursor *c, uint64_t *out);
LebStatus leb_read_s32(ByteCursor *c, int32_t *out);
LebStatus leb_read_s33(ByteCursor *c, int64_t *out);
LebStatus leb_read_s64(ByteCursor *c, int64_t *out);
LebStatus leb_read_u8(ByteCursor *c, uint8_t *out);
LebStatus leb_read_u32_le(ByteCursor *c, uint32_t *out);
LebStatus leb_skip_bytes(ByteCursor *c, size_t n);

size_t leb_write_u32(uint8_t *dst, uint32_t v);
size_t leb_write_u32_padded(uint8_t *dst, uint32_t v, size_t width);
size_t leb_write_s32(uint8_t *dst, int32_t v);
size_t leb_write_s64(uint8_t *dst, int64_t v);

#endif
