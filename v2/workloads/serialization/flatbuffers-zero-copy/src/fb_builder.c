#include "fb_builder.h"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdlib.h>

static void fb_grow_buffer(FbBuilder *b, size_t needed_extra) {
    size_t used = b->cap - b->head;
    size_t new_cap = b->cap ? b->cap : 1024u;
    while (new_cap - used < needed_extra) {
        new_cap *= 2u;
    }
    uint8_t *nb = (uint8_t *)glorp_malloc(new_cap);
    if (!nb) __builtin_trap();
    size_t new_head = new_cap - used;
    if (used > 0) {
        /* Exercises Wasm bulk-memory memory.copy */
        memcpy(nb + new_head, b->buf + b->head, used);
    }
    if (b->buf) glorp_free(b->buf);
    b->buf = nb;
    b->cap = new_cap;
    b->head = new_head;
}

static void fb_vt_rehash(FbBuilder *b, size_t new_cap) {
    FbVtableBucket *nb = (FbVtableBucket *)glorp_calloc(new_cap, sizeof(FbVtableBucket));
    if (!nb) __builtin_trap();
    size_t mask = new_cap - 1u;
    for (size_t i = 0; i < b->vt_cap; i++) {
        if (b->vt_buckets[i].vtable_off == 0) continue;
        size_t idx = b->vt_buckets[i].hash & mask;
        while (nb[idx].vtable_off != 0) idx = (idx + 1u) & mask;
        nb[idx] = b->vt_buckets[i];
    }
    if (b->vt_buckets) glorp_free(b->vt_buckets);
    b->vt_buckets = nb;
    b->vt_cap = new_cap;
}

void fb_builder_init(FbBuilder *b, size_t initial_cap) {
    memset(b, 0, sizeof(*b));
    if (initial_cap < 256u) initial_cap = 256u;
    b->buf = (uint8_t *)glorp_malloc(initial_cap);
    if (!b->buf) __builtin_trap();
    b->cap = initial_cap;
    b->head = initial_cap;
    b->min_align = 1u;
    b->vt_cap = 64u;
    b->vt_buckets = (FbVtableBucket *)glorp_calloc(b->vt_cap, sizeof(FbVtableBucket));
    if (!b->vt_buckets) __builtin_trap();
}

void fb_builder_reset(FbBuilder *b) {
    b->head = b->cap;
    b->min_align = 1u;
    b->nested = false;
    b->field_count = 0;
    b->max_slot = 0;
    b->vt_count = 0;
    b->vtables_written = 0;
    b->vtables_deduped = 0;
    b->bytes_saved = 0;
    b->finished = false;
    memset(b->vt_buckets, 0, b->vt_cap * sizeof(FbVtableBucket));
}

void fb_prep(FbBuilder *b, size_t size, size_t additional_bytes) {
    if (size > b->min_align) b->min_align = size;
    size_t used = b->cap - b->head;
    size_t align_size = (~(used + additional_bytes) + 1u) & (size - 1u);
    size_t need = align_size + size + additional_bytes;
    if (b->head < need) {
        fb_grow_buffer(b, need);
    }
    if (align_size > 0) {
        b->head -= align_size;
        /* Exercises Wasm bulk-memory memory.fill */
        memset(b->buf + b->head, 0, align_size);
    }
}

void fb_push_bytes(FbBuilder *b, const void *src, size_t len) {
    if (b->head < len) fb_grow_buffer(b, len);
    b->head -= len;
    if (len > 0) memcpy(b->buf + b->head, src, len);
}

void fb_push_u8(FbBuilder *b, uint8_t v) {
    fb_prep(b, 1u, 0u);
    b->head -= 1u;
    b->buf[b->head] = v;
}

void fb_push_u16(FbBuilder *b, uint16_t v) {
    fb_prep(b, 2u, 0u);
    b->head -= 2u;
    fb_write_u16(b->buf + b->head, v);
}

void fb_push_i16(FbBuilder *b, int16_t v) {
    fb_prep(b, 2u, 0u);
    b->head -= 2u;
    fb_write_i16(b->buf + b->head, v);
}

void fb_push_u32(FbBuilder *b, uint32_t v) {
    fb_prep(b, 4u, 0u);
    b->head -= 4u;
    fb_write_u32(b->buf + b->head, v);
}

void fb_push_i32(FbBuilder *b, int32_t v) {
    fb_prep(b, 4u, 0u);
    b->head -= 4u;
    fb_write_i32(b->buf + b->head, v);
}

void fb_push_u64(FbBuilder *b, uint64_t v) {
    fb_prep(b, 8u, 0u);
    b->head -= 8u;
    fb_write_u64(b->buf + b->head, v);
}

void fb_push_i64(FbBuilder *b, int64_t v) {
    fb_prep(b, 8u, 0u);
    b->head -= 8u;
    fb_write_i64(b->buf + b->head, v);
}

void fb_push_f32(FbBuilder *b, float v) {
    fb_prep(b, 4u, 0u);
    b->head -= 4u;
    fb_write_f32(b->buf + b->head, v);
}

void fb_push_f64(FbBuilder *b, double v) {
    fb_prep(b, 8u, 0u);
    b->head -= 8u;
    fb_write_f64(b->buf + b->head, v);
}

void fb_push_uoffset(FbBuilder *b, fb_uoffset_t off) {
    fb_prep(b, 4u, 0u);
    fb_uoffset_t cur = fb_builder_offset(b) + 4u;
    fb_uoffset_t rel = cur - off;
    b->head -= 4u;
    fb_write_u32(b->buf + b->head, rel);
}

fb_uoffset_t fb_create_string(FbBuilder *b, const char *s, size_t len) {
    fb_prep(b, 4u, len + 1u);
    b->head -= 1u;
    b->buf[b->head] = 0; /* trailing NUL required by FlatBuffers spec */
    fb_push_bytes(b, s, len);
    fb_push_u32(b, (uint32_t)len);
    return fb_builder_offset(b);
}

void fb_start_vector(FbBuilder *b, size_t elem_size, size_t count, size_t align) {
    fb_prep(b, 4u, elem_size * count);
    fb_prep(b, align, elem_size * count);
}

fb_uoffset_t fb_end_vector(FbBuilder *b, size_t count) {
    fb_push_u32(b, (uint32_t)count);
    return fb_builder_offset(b);
}

fb_uoffset_t fb_create_u32_vector(FbBuilder *b, const uint32_t *vals, size_t count) {
    fb_start_vector(b, 4u, count, 4u);
    for (size_t i = count; i > 0; i--) {
        fb_push_u32(b, vals[i - 1u]);
    }
    return fb_end_vector(b, count);
}

fb_uoffset_t fb_create_f32_vector(FbBuilder *b, const float *vals, size_t count) {
    fb_start_vector(b, 4u, count, 4u);
    for (size_t i = count; i > 0; i--) {
        fb_push_f32(b, vals[i - 1u]);
    }
    return fb_end_vector(b, count);
}

fb_uoffset_t fb_create_offset_vector(FbBuilder *b, const fb_uoffset_t *offs, size_t count) {
    fb_start_vector(b, 4u, count, 4u);
    for (size_t i = count; i > 0; i--) {
        fb_push_uoffset(b, offs[i - 1u]);
    }
    return fb_end_vector(b, count);
}

/* Extract a u32 key field directly from an already-built table inside the builder buffer */
static uint32_t fb_builder_read_table_u32_key(const FbBuilder *b, fb_uoffset_t tbl_off, uint16_t slot) {
    size_t tbl_pos = b->cap - (size_t)tbl_off;
    fb_soffset_t vt_rel = fb_read_i32(b->buf + tbl_pos);
    size_t vt_pos = (size_t)((int64_t)tbl_pos - (int64_t)vt_rel);
    uint16_t vt_len = fb_read_u16(b->buf + vt_pos);
    uint16_t slot_byte = (uint16_t)(4u + 2u * slot);
    if (slot_byte + 2u > vt_len) return 0u;
    uint16_t field_off = fb_read_u16(b->buf + vt_pos + slot_byte);
    if (field_off == 0) return 0u;
    return fb_read_u32(b->buf + tbl_pos + field_off);
}

/* In-place deterministic heapsort of table offsets by u32 key before vector serialization */
fb_uoffset_t fb_create_sorted_table_vector_u32(
    FbBuilder *b,
    fb_uoffset_t *table_offs,
    size_t count,
    uint16_t key_vtable_slot
) {
    if (count > 1u) {
        /* Build max-heap */
        for (size_t start = count / 2u; start > 0; start--) {
            size_t root = start - 1u;
            while (root * 2u + 1u < count) {
                size_t child = root * 2u + 1u;
                uint32_t ck = fb_builder_read_table_u32_key(b, table_offs[child], key_vtable_slot);
                if (child + 1u < count) {
                    uint32_t rk = fb_builder_read_table_u32_key(b, table_offs[child + 1u], key_vtable_slot);
                    if (rk > ck) {
                        child++;
                        ck = rk;
                    }
                }
                uint32_t rootk = fb_builder_read_table_u32_key(b, table_offs[root], key_vtable_slot);
                if (rootk < ck) {
                    fb_uoffset_t tmp = table_offs[root];
                    table_offs[root] = table_offs[child];
                    table_offs[child] = tmp;
                    root = child;
                } else {
                    break;
                }
            }
        }
        /* Extract sorted order */
        for (size_t end = count - 1u; end > 0; end--) {
            fb_uoffset_t tmp = table_offs[0];
            table_offs[0] = table_offs[end];
            table_offs[end] = tmp;
            size_t root = 0;
            while (root * 2u + 1u < end) {
                size_t child = root * 2u + 1u;
                uint32_t ck = fb_builder_read_table_u32_key(b, table_offs[child], key_vtable_slot);
                if (child + 1u < end) {
                    uint32_t rk = fb_builder_read_table_u32_key(b, table_offs[child + 1u], key_vtable_slot);
                    if (rk > ck) {
                        child++;
                        ck = rk;
                    }
                }
                uint32_t rootk = fb_builder_read_table_u32_key(b, table_offs[root], key_vtable_slot);
                if (rootk < ck) {
                    fb_uoffset_t t2 = table_offs[root];
                    table_offs[root] = table_offs[child];
                    table_offs[child] = t2;
                    root = child;
                } else {
                    break;
                }
            }
        }
    }
    return fb_create_offset_vector(b, table_offs, count);
}

static void fb_track_field(FbBuilder *b, uint16_t slot) {
    if (!b->nested || b->field_count >= FB_MAX_TABLE_FIELDS || slot >= FB_MAX_TABLE_FIELDS) {
        __builtin_trap();
    }
    b->fields[b->field_count].off = fb_builder_offset(b);
    b->fields[b->field_count].slot = slot;
    b->field_count++;
    if (slot + 1u > b->max_slot) b->max_slot = (uint16_t)(slot + 1u);
}

void fb_start_table(FbBuilder *b) {
    if (b->nested) __builtin_trap();
    b->nested = true;
    b->field_count = 0;
    b->max_slot = 0;
    b->table_start = fb_builder_offset(b);
}

void fb_add_u8(FbBuilder *b, uint16_t slot, uint8_t v, uint8_t def) {
    if (v == def) return;
    fb_push_u8(b, v);
    fb_track_field(b, slot);
}

void fb_add_u16(FbBuilder *b, uint16_t slot, uint16_t v, uint16_t def) {
    if (v == def) return;
    fb_push_u16(b, v);
    fb_track_field(b, slot);
}

void fb_add_i32(FbBuilder *b, uint16_t slot, int32_t v, int32_t def) {
    if (v == def) return;
    fb_push_i32(b, v);
    fb_track_field(b, slot);
}

void fb_add_u32(FbBuilder *b, uint16_t slot, uint32_t v, uint32_t def) {
    if (v == def) return;
    fb_push_u32(b, v);
    fb_track_field(b, slot);
}

void fb_add_i64(FbBuilder *b, uint16_t slot, int64_t v, int64_t def) {
    if (v == def) return;
    fb_push_i64(b, v);
    fb_track_field(b, slot);
}

void fb_add_u64(FbBuilder *b, uint16_t slot, uint64_t v, uint64_t def) {
    if (v == def) return;
    fb_push_u64(b, v);
    fb_track_field(b, slot);
}

void fb_add_f32(FbBuilder *b, uint16_t slot, float v, float def) {
    uint32_t vb, db;
    memcpy(&vb, &v, 4u);
    memcpy(&db, &def, 4u);
    if (vb == db) return;
    fb_push_f32(b, v);
    fb_track_field(b, slot);
}

void fb_add_f64(FbBuilder *b, uint16_t slot, double v, double def) {
    uint64_t vb, db;
    memcpy(&vb, &v, 8u);
    memcpy(&db, &def, 8u);
    if (vb == db) return;
    fb_push_f64(b, v);
    fb_track_field(b, slot);
}

void fb_add_offset(FbBuilder *b, uint16_t slot, fb_uoffset_t off) {
    if (off == 0) return;
    fb_push_uoffset(b, off);
    fb_track_field(b, slot);
}

void fb_add_struct(FbBuilder *b, uint16_t slot, const void *data, size_t size, size_t align) {
    fb_prep(b, align, size);
    fb_push_bytes(b, data, size);
    fb_track_field(b, slot);
}

fb_uoffset_t fb_end_table(FbBuilder *b) {
    if (!b->nested) __builtin_trap();

    /* Reserve 4 bytes at start of table for signed vtable back-offset */
    fb_push_i32(b, 0);
    fb_uoffset_t table_off = fb_builder_offset(b);
    uint16_t table_size = (uint16_t)(table_off - b->table_start);

    /* Construct candidate vtable on stack */
    uint16_t vtable_entries = b->max_slot;
    uint16_t vtable_bytes = (uint16_t)(FB_VTABLE_HEADER_SIZE + vtable_entries * 2u);
    uint16_t vt_tmp[2u + FB_MAX_TABLE_FIELDS];
    memset(vt_tmp, 0, vtable_bytes);
    vt_tmp[0] = vtable_bytes;
    vt_tmp[1] = table_size;

    for (uint16_t i = 0; i < b->field_count; i++) {
        uint16_t rel = (uint16_t)(table_off - b->fields[i].off);
        vt_tmp[2u + b->fields[i].slot] = rel;
    }

    /* Deduplicate vtable via XXH32 open-addressing hash table */
    uint32_t h = XXH32(vt_tmp, vtable_bytes, 0xFB7A81E5u);
    if (h == 0) h = 1u;

    fb_uoffset_t existing_vt = 0;
    size_t mask = b->vt_cap - 1u;
    size_t idx = h & mask;
    while (b->vt_buckets[idx].vtable_off != 0) {
        if (b->vt_buckets[idx].hash == h) {
            fb_uoffset_t cand_off = b->vt_buckets[idx].vtable_off;
            const uint8_t *cand_ptr = b->buf + (b->cap - (size_t)cand_off);
            uint16_t cand_len = fb_read_u16(cand_ptr);
            if (cand_len == vtable_bytes && memcmp(cand_ptr, vt_tmp, vtable_bytes) == 0) {
                existing_vt = cand_off;
                break;
            }
        }
        idx = (idx + 1u) & mask;
    }

    fb_uoffset_t chosen_vt;
    if (existing_vt != 0) {
        chosen_vt = existing_vt;
        b->vtables_deduped++;
        b->bytes_saved += vtable_bytes;
    } else {
        fb_prep(b, 2u, vtable_bytes);
        fb_push_bytes(b, vt_tmp, vtable_bytes);
        chosen_vt = fb_builder_offset(b);
        b->vtables_written++;

        if ((b->vt_count + 1u) * 10u >= b->vt_cap * 7u) {
            fb_vt_rehash(b, b->vt_cap * 2u);
            mask = b->vt_cap - 1u;
            idx = h & mask;
            while (b->vt_buckets[idx].vtable_off != 0) idx = (idx + 1u) & mask;
        }
        b->vt_buckets[idx].hash = h;
        b->vt_buckets[idx].vtable_off = chosen_vt;
        b->vt_count++;
    }

    /* Patch table's signed vtable soffset: vt_pos = tbl_pos - soffset => soffset = chosen_vt - table_off */
    fb_soffset_t vt_soff = (fb_soffset_t)((int64_t)chosen_vt - (int64_t)table_off);
    fb_write_i32(b->buf + (b->cap - (size_t)table_off), vt_soff);

    b->nested = false;
    b->field_count = 0;
    b->max_slot = 0;
    return table_off;
}

void fb_finish_with_ident(FbBuilder *b, fb_uoffset_t root_table, const char ident[4]) {
    fb_prep(b, b->min_align, 4u + FB_FILE_IDENT_LEN);
    fb_push_bytes(b, ident, FB_FILE_IDENT_LEN);
    fb_push_uoffset(b, root_table);
    b->finished = true;
}
