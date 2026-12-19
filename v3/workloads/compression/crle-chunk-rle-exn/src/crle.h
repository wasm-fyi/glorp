#ifndef CRLE_H
#define CRLE_H

#include <stdint.h>
#include <stddef.h>

#define CRLE_MAGIC 0x43524C45u /* 'CRLE' */

typedef struct {
    uint32_t magic;
    uint32_t raw_len;
    uint32_t payload_len;
    uint32_t xxh32;
} CrleHeader;

/* Encodes src[0..src_len-1] into out_buf (header + CRLE packets). Returns total bytes written. */
size_t crle_encode_frame(const uint8_t *src, uint32_t src_len, uint8_t *out_buf, size_t out_cap);

/* Wasm 3.0 try_table + tail-call guarded chunk decoder (implemented in src/crle_exn.wat).
 * Returns decoded length >= 0 on success, or negative exception error code on trap:
 *   -10000 - ... : $tag_truncated
 *   -20000 - ... : $tag_overrun
 *   -30000 - ... : $tag_bad_header
 */
int32_t crle_decode_chunk_exn(const uint8_t *frame_ptr, uint32_t frame_len, uint8_t *out_ptr, uint32_t out_cap);

#endif /* CRLE_H */
