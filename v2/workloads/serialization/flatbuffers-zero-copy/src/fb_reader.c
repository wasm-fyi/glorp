#include "fb_reader.h"

size_t fb_table_field_pos(const uint8_t *buf, size_t table_pos, uint16_t slot) {
    fb_soffset_t vt_soff = fb_read_i32(buf + table_pos);
    size_t vt_pos = (size_t)((int64_t)table_pos - (int64_t)vt_soff);
    uint16_t vt_len = fb_read_u16(buf + vt_pos);
    uint16_t slot_byte = (uint16_t)(4u + 2u * slot);
    if (slot_byte + 2u > vt_len) return 0;
    uint16_t foff = fb_read_u16(buf + vt_pos + slot_byte);
    if (foff == 0) return 0;
    return table_pos + (size_t)foff;
}

uint8_t fb_get_u8(const uint8_t *buf, size_t table_pos, uint16_t slot, uint8_t def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? buf[p] : def;
}

uint16_t fb_get_u16(const uint8_t *buf, size_t table_pos, uint16_t slot, uint16_t def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? fb_read_u16(buf + p) : def;
}

int32_t fb_get_i32(const uint8_t *buf, size_t table_pos, uint16_t slot, int32_t def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? fb_read_i32(buf + p) : def;
}

uint32_t fb_get_u32(const uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? fb_read_u32(buf + p) : def;
}

int64_t fb_get_i64(const uint8_t *buf, size_t table_pos, uint16_t slot, int64_t def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? fb_read_i64(buf + p) : def;
}

uint64_t fb_get_u64(const uint8_t *buf, size_t table_pos, uint16_t slot, uint64_t def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? fb_read_u64(buf + p) : def;
}

float fb_get_f32(const uint8_t *buf, size_t table_pos, uint16_t slot, float def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? fb_read_f32(buf + p) : def;
}

double fb_get_f64(const uint8_t *buf, size_t table_pos, uint16_t slot, double def) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    return p ? fb_read_f64(buf + p) : def;
}

const char *fb_get_string(const uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t *out_len) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) {
        if (out_len) *out_len = 0;
        return NULL;
    }
    size_t sp = p + (size_t)fb_read_u32(buf + p);
    if (out_len) *out_len = fb_read_u32(buf + sp);
    return (const char *)(buf + sp + 4u);
}

size_t fb_get_subtable(const uint8_t *buf, size_t table_pos, uint16_t slot) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) return 0;
    return p + (size_t)fb_read_u32(buf + p);
}

size_t fb_get_vector_pos(const uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t *out_len) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) {
        if (out_len) *out_len = 0;
        return 0;
    }
    size_t vp = p + (size_t)fb_read_u32(buf + p);
    if (out_len) *out_len = fb_read_u32(buf + vp);
    return vp;
}

size_t fb_vector_table_at(const uint8_t *buf, size_t vec_pos, uint32_t index) {
    size_t elem_pos = vec_pos + 4u + (size_t)index * 4u;
    return elem_pos + (size_t)fb_read_u32(buf + elem_pos);
}

const char *fb_vector_string_at(const uint8_t *buf, size_t vec_pos, uint32_t index, uint32_t *out_len) {
    size_t elem_pos = vec_pos + 4u + (size_t)index * 4u;
    size_t sp = elem_pos + (size_t)fb_read_u32(buf + elem_pos);
    if (out_len) *out_len = fb_read_u32(buf + sp);
    return (const char *)(buf + sp + 4u);
}

size_t fb_lookup_table_by_u32_key(
    const uint8_t *buf,
    size_t vec_pos,
    uint32_t count,
    uint16_t key_slot,
    uint32_t target_key
) {
    uint32_t lo = 0;
    uint32_t hi = count;
    while (lo < hi) {
        uint32_t mid = lo + ((hi - lo) >> 1);
        size_t tbl = fb_vector_table_at(buf, vec_pos, mid);
        uint32_t k = fb_get_u32(buf, tbl, key_slot, 0u);
        if (k == target_key) return tbl;
        if (k < target_key) lo = mid + 1u;
        else hi = mid;
    }
    return 0;
}

bool fb_mutate_u16(uint8_t *buf, size_t table_pos, uint16_t slot, uint16_t val) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) return false;
    fb_write_u16(buf + p, val);
    return true;
}

bool fb_mutate_u32(uint8_t *buf, size_t table_pos, uint16_t slot, uint32_t val) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) return false;
    fb_write_u32(buf + p, val);
    return true;
}

bool fb_mutate_i64(uint8_t *buf, size_t table_pos, uint16_t slot, int64_t val) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) return false;
    fb_write_i64(buf + p, val);
    return true;
}

bool fb_mutate_f32(uint8_t *buf, size_t table_pos, uint16_t slot, float val) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) return false;
    fb_write_f32(buf + p, val);
    return true;
}

bool fb_mutate_struct_f32(uint8_t *buf, size_t table_pos, uint16_t slot, size_t byte_off, float val) {
    size_t p = fb_table_field_pos(buf, table_pos, slot);
    if (!p) return false;
    fb_write_f32(buf + p + byte_off, val);
    return true;
}
