#ifndef GLORP_FB_READER_H
#define GLORP_FB_READER_H

#include "fb_types.h"

static inline size_t fb_root_table_pos(const uint8_t *buf) {
    return (size_t)fb_read_u32(buf);
}

/* Zero-copy vtable slot lookup -> returns byte offset from buffer start, or 0 if absent */
size_t fb_table_field_pos(const uint8_t *buf, size_t table_pos, uint16_t slot);

uint8_t  fb_get_u8(const uint8_t *buf, size_t table_pos, uint16_t slot, uint8_t def);
uint16_t fb_get_u16(const uint8_t *buf, size_t table_pos, uint16_t slot, uint16_t def);
int32_t  fb_get_i32(const uint8_t *buf, size_t table_pos, uint16_t slot, int32_t def);
uint32_t fb_get_u32(const uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t def);
int64_t  fb_get_i64(const uint8_t *buf, size_t table_pos, uint16_t slot, int64_t def);
uint64_t fb_get_u64(const uint8_t *buf, size_t table_pos, uint16_t slot, uint64_t def);
float    fb_get_f32(const uint8_t *buf, size_t table_pos, uint16_t slot, float def);
double   fb_get_f64(const uint8_t *buf, size_t table_pos, uint16_t slot, double def);

const char *fb_get_string(const uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t *out_len);
size_t      fb_get_subtable(const uint8_t *buf, size_t table_pos, uint16_t slot);
size_t      fb_get_vector_pos(const uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t *out_len);
size_t      fb_vector_table_at(const uint8_t *buf, size_t vec_pos, uint32_t index);
const char *fb_vector_string_at(const uint8_t *buf, size_t vec_pos, uint32_t index, uint32_t *out_len);

/* Zero-copy LookupByKey binary search directly inside a sorted vector of tables */
size_t fb_lookup_table_by_u32_key(
    const uint8_t *buf,
    size_t vec_pos,
    uint32_t count,
    uint16_t key_slot,
    uint32_t target_key
);

/* In-place zero-copy scalar & struct mutators (returns true if field is present and mutated) */
bool fb_mutate_u16(uint8_t *buf, size_t table_pos, uint16_t slot, uint16_t val);
bool fb_mutate_u32(uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t val);
bool fb_mutate_i64(uint8_t *buf, size_t table_pos, uint16_t slot, int64_t val);
bool fb_mutate_f32(uint8_t *buf, size_t table_pos, uint16_t slot, float val);
bool fb_mutate_struct_f32(uint8_t *buf, size_t table_pos, uint16_t slot, size_t byte_off, float val);

#endif /* GLORP_FB_READER_H */
