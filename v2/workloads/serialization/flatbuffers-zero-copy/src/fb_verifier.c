#include "fb_verifier.h"
#include "glorp_shim.h"

typedef FbVerifyStatus (*FbFieldVerifyFn)(
    FbVerifier *v,
    size_t table_pos,
    size_t vt_pos,
    uint16_t vt_len,
    uint16_t tbl_len,
    size_t field_pos,
    const FbFieldSpec *spec
);

/* Forward declaration */
static FbVerifyStatus fb_verify_table(FbVerifier *v, size_t table_pos, const FbTableSchema *schema);

static inline bool fb_check_range(const FbVerifier *v, size_t pos, size_t size, size_t align) {
    if (align > 1u && (pos & (align - 1u)) != 0) return false;
    if (pos > v->len || size > v->len - pos) return false;
    return true;
}

static uint32_t fb_hash_u32(uint32_t x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

static void fb_visited_rehash(FbVerifier *v, size_t new_cap) {
    FbVisitEntry *nv = (FbVisitEntry *)glorp_calloc(new_cap, sizeof(FbVisitEntry));
    if (!nv) __builtin_trap();
    size_t mask = new_cap - 1u;
    for (size_t i = 0; i < v->visited_cap; i++) {
        if (v->visited[i].table_pos == 0) continue;
        size_t idx = fb_hash_u32(v->visited[i].table_pos) & mask;
        while (nv[idx].table_pos != 0) idx = (idx + 1u) & mask;
        nv[idx] = v->visited[i];
    }
    if (v->visited) glorp_free(v->visited);
    v->visited = nv;
    v->visited_cap = new_cap;
}

/* Returns 0=not seen, 1=currently visiting (CYCLE!), 2=already verified (DAG reuse) */
static uint8_t fb_visit_lookup(const FbVerifier *v, size_t table_pos) {
    uint32_t key = (uint32_t)(table_pos + 1u);
    size_t mask = v->visited_cap - 1u;
    size_t idx = fb_hash_u32(key) & mask;
    while (v->visited[idx].table_pos != 0) {
        if (v->visited[idx].table_pos == key) return v->visited[idx].state;
        idx = (idx + 1u) & mask;
    }
    return 0;
}

static void fb_visit_set(FbVerifier *v, size_t table_pos, uint8_t state) {
    uint32_t key = (uint32_t)(table_pos + 1u);
    if ((v->visited_count + 1u) * 10u >= v->visited_cap * 7u) {
        fb_visited_rehash(v, v->visited_cap * 2u);
    }
    size_t mask = v->visited_cap - 1u;
    size_t idx = fb_hash_u32(key) & mask;
    while (v->visited[idx].table_pos != 0) {
        if (v->visited[idx].table_pos == key) {
            v->visited[idx].state = state;
            return;
        }
        idx = (idx + 1u) & mask;
    }
    v->visited[idx].table_pos = key;
    v->visited[idx].state = state;
    v->visited_count++;
}

static FbVerifyStatus fb_verify_string_at(const FbVerifier *v, size_t str_pos) {
    if (!fb_check_range(v, str_pos, 4u, 4u)) return FB_ERR_OOB_OFFSET;
    uint32_t slen = fb_read_u32(v->buf + str_pos);
    if (slen > v->len || (size_t)slen + 1u > v->len - (str_pos + 4u)) {
        return FB_ERR_VECTOR_OOB;
    }
    /* FlatBuffers strings MUST be NUL-terminated */
    if (v->buf[str_pos + 4u + (size_t)slen] != 0) {
        return FB_ERR_STRING_NUL;
    }
    return FB_OK;
}

static FbVerifyStatus verify_scalar_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + spec->elem_size > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, spec->elem_size, spec->align)) return FB_ERR_ALIGNMENT;
    return FB_OK;
}

static FbVerifyStatus verify_struct_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + spec->elem_size > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, spec->elem_size, spec->align)) return FB_ERR_ALIGNMENT;
    return FB_OK;
}

static FbVerifyStatus verify_string_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len; (void)spec;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + 4u > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, 4u, 4u)) return FB_ERR_ALIGNMENT;
    uint32_t uoff = fb_read_u32(v->buf + field_pos);
    if (uoff == 0 || (size_t)uoff > v->len - field_pos) return FB_ERR_OOB_OFFSET;
    return fb_verify_string_at(v, field_pos + (size_t)uoff);
}

static FbVerifyStatus verify_vec_scalar_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + 4u > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, 4u, 4u)) return FB_ERR_ALIGNMENT;
    uint32_t uoff = fb_read_u32(v->buf + field_pos);
    if (uoff == 0 || (size_t)uoff > v->len - field_pos) return FB_ERR_OOB_OFFSET;
    size_t vec_pos = field_pos + (size_t)uoff;
    if (!fb_check_range(v, vec_pos, 4u, 4u)) return FB_ERR_VECTOR_OOB;
    uint32_t count = fb_read_u32(v->buf + vec_pos);
    if (spec->elem_size == 0 || count > (v->len - (vec_pos + 4u)) / spec->elem_size) {
        return FB_ERR_VECTOR_OOB;
    }
    if (count > 0 && !fb_check_range(v, vec_pos + 4u, (size_t)count * spec->elem_size, spec->align)) {
        return FB_ERR_ALIGNMENT;
    }
    return FB_OK;
}

static FbVerifyStatus verify_vec_string_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len; (void)spec;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + 4u > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, 4u, 4u)) return FB_ERR_ALIGNMENT;
    uint32_t uoff = fb_read_u32(v->buf + field_pos);
    if (uoff == 0 || (size_t)uoff > v->len - field_pos) return FB_ERR_OOB_OFFSET;
    size_t vec_pos = field_pos + (size_t)uoff;
    if (!fb_check_range(v, vec_pos, 4u, 4u)) return FB_ERR_VECTOR_OOB;
    uint32_t count = fb_read_u32(v->buf + vec_pos);
    if (count > (v->len - (vec_pos + 4u)) / 4u) return FB_ERR_VECTOR_OOB;
    for (uint32_t i = 0; i < count; i++) {
        size_t elem_pos = vec_pos + 4u + (size_t)i * 4u;
        uint32_t soff = fb_read_u32(v->buf + elem_pos);
        if (soff == 0 || (size_t)soff > v->len - elem_pos) return FB_ERR_OOB_OFFSET;
        FbVerifyStatus st = fb_verify_string_at(v, elem_pos + (size_t)soff);
        if (st != FB_OK) return st;
    }
    return FB_OK;
}

static FbVerifyStatus verify_vec_table_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + 4u > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, 4u, 4u)) return FB_ERR_ALIGNMENT;
    uint32_t uoff = fb_read_u32(v->buf + field_pos);
    if (uoff == 0 || (size_t)uoff > v->len - field_pos) return FB_ERR_OOB_OFFSET;
    size_t vec_pos = field_pos + (size_t)uoff;
    if (!fb_check_range(v, vec_pos, 4u, 4u)) return FB_ERR_VECTOR_OOB;
    uint32_t count = fb_read_u32(v->buf + vec_pos);
    if (count > (v->len - (vec_pos + 4u)) / 4u) return FB_ERR_VECTOR_OOB;
    for (uint32_t i = 0; i < count; i++) {
        size_t elem_pos = vec_pos + 4u + (size_t)i * 4u;
        uint32_t toff = fb_read_u32(v->buf + elem_pos);
        if (toff == 0 || (size_t)toff > v->len - elem_pos) return FB_ERR_OOB_OFFSET;
        FbVerifyStatus st = fb_verify_table(v, elem_pos + (size_t)toff, spec->sub_schema);
        if (st != FB_OK) return st;
    }
    return FB_OK;
}

static FbVerifyStatus verify_subtable_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + 4u > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, 4u, 4u)) return FB_ERR_ALIGNMENT;
    uint32_t toff = fb_read_u32(v->buf + field_pos);
    if (toff == 0 || (size_t)toff > v->len - field_pos) return FB_ERR_OOB_OFFSET;
    return fb_verify_table(v, field_pos + (size_t)toff, spec->sub_schema);
}

static FbVerifyStatus verify_union_type_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    (void)vt_pos; (void)vt_len;
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + 1u > tbl_len) return FB_ERR_FIELD_OOB;
    uint8_t utype = v->buf[field_pos];
    if (spec->union_schema && utype > spec->union_schema->max_type) {
        return FB_ERR_UNION_TYPE;
    }
    return FB_OK;
}

static FbVerifyStatus verify_union_val_field(
    FbVerifier *v, size_t table_pos, size_t vt_pos, uint16_t vt_len,
    uint16_t tbl_len, size_t field_pos, const FbFieldSpec *spec
) {
    size_t rel = field_pos - table_pos;
    if (rel < 4u || rel + 4u > tbl_len) return FB_ERR_FIELD_OOB;
    if (!fb_check_range(v, field_pos, 4u, 4u)) return FB_ERR_ALIGNMENT;
    uint16_t type_slot_byte = (uint16_t)(4u + 2u * spec->aux_slot);
    uint8_t utype = 0;
    if (type_slot_byte + 2u <= vt_len) {
        uint16_t type_off = fb_read_u16(v->buf + vt_pos + type_slot_byte);
        if (type_off >= 4u && type_off < tbl_len) {
            utype = v->buf[table_pos + type_off];
        }
    }
    if (!spec->union_schema || utype == 0 || utype > spec->union_schema->max_type) {
        return FB_ERR_UNION_TYPE;
    }
    const FbTableSchema *variant = spec->union_schema->variants[utype];
    if (!variant) return FB_ERR_UNION_TYPE;
    uint32_t toff = fb_read_u32(v->buf + field_pos);
    if (toff == 0 || (size_t)toff > v->len - field_pos) return FB_ERR_OOB_OFFSET;
    return fb_verify_table(v, field_pos + (size_t)toff, variant);
}

/* Wasm 2.0 reference-types: explicit funcref table storing field verifier handlers */
#if defined(__wasm_reference_types__)
typedef FbVerifyStatus (*__funcref FbFieldVerifyFuncref)(
    FbVerifier *v,
    size_t table_pos,
    size_t vt_pos,
    uint16_t vt_len,
    uint16_t tbl_len,
    size_t field_pos,
    const FbFieldSpec *spec
);
static FbFieldVerifyFuncref g_verifier_funcref_table[0];
static int g_verifier_table_ready = 0;
#endif

static const FbFieldVerifyFn g_field_verifiers[FB_FIELD_KIND_COUNT] = {
    verify_scalar_field,
    verify_struct_field,
    verify_string_field,
    verify_vec_scalar_field,
    verify_vec_string_field,
    verify_vec_table_field,
    verify_subtable_field,
    verify_union_type_field,
    verify_union_val_field,
};

void fb_verifier_init_dispatch(void) {
#if defined(__wasm_reference_types__)
    if (!g_verifier_table_ready) {
        int base = __builtin_wasm_table_grow(
            g_verifier_funcref_table,
            (FbFieldVerifyFuncref)__builtin_wasm_ref_null_func(),
            FB_FIELD_KIND_COUNT
        );
        if (base >= 0) {
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 0, (FbFieldVerifyFuncref)verify_scalar_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 1, (FbFieldVerifyFuncref)verify_struct_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 2, (FbFieldVerifyFuncref)verify_string_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 3, (FbFieldVerifyFuncref)verify_vec_scalar_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 4, (FbFieldVerifyFuncref)verify_vec_string_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 5, (FbFieldVerifyFuncref)verify_vec_table_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 6, (FbFieldVerifyFuncref)verify_subtable_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 7, (FbFieldVerifyFuncref)verify_union_type_field);
            __builtin_wasm_table_set(g_verifier_funcref_table, base + 8, (FbFieldVerifyFuncref)verify_union_val_field);
            g_verifier_table_ready = 1;
        }
    }
#endif
}

static FbVerifyStatus fb_dispatch_field_verify(
    FbVerifier *v,
    size_t table_pos,
    size_t vt_pos,
    uint16_t vt_len,
    uint16_t tbl_len,
    size_t field_pos,
    const FbFieldSpec *spec
) {
    uint8_t kind = spec->kind;
    if (kind >= FB_FIELD_KIND_COUNT) return FB_ERR_BAD_VTABLE;
#if defined(__wasm_reference_types__)
    /* Query Wasm 2.0 funcref table (emits table.size / table.get / ref.is_null) */
    if ((int)kind >= __builtin_wasm_table_size(g_verifier_funcref_table)) {
        return FB_ERR_BAD_VTABLE;
    }
    FbFieldVerifyFuncref ref = __builtin_wasm_table_get(g_verifier_funcref_table, (int)kind);
    return ref(v, table_pos, vt_pos, vt_len, tbl_len, field_pos, spec);
#else
    return g_field_verifiers[kind](v, table_pos, vt_pos, vt_len, tbl_len, field_pos, spec);
#endif
}

static FbVerifyStatus fb_verify_table(FbVerifier *v, size_t table_pos, const FbTableSchema *schema) {
    if (v->cur_depth >= v->max_depth) return FB_ERR_DEPTH_LIMIT;
    if (!fb_check_range(v, table_pos, 4u, 4u)) return FB_ERR_OOB_OFFSET;

    /* DAG cycle / reuse check */
    uint8_t st = fb_visit_lookup(v, table_pos);
    if (st == 1u) return FB_ERR_CYCLE;
    if (st == 2u) {
        v->dag_reuses++;
        return FB_OK;
    }

    if (v->tables_verified >= v->max_tables) return FB_ERR_TABLE_LIMIT;
    v->tables_verified++;

    /* Resolve signed vtable back-offset */
    fb_soffset_t vt_soff = fb_read_i32(v->buf + table_pos);
    int64_t vt_pos_i64 = (int64_t)table_pos - (int64_t)vt_soff;
    if (vt_pos_i64 < 0 || (uint64_t)vt_pos_i64 + 4u > v->len) return FB_ERR_BAD_VTABLE;
    size_t vt_pos = (size_t)vt_pos_i64;
    if ((vt_pos & 1u) != 0) return FB_ERR_ALIGNMENT;

    uint16_t vt_len = fb_read_u16(v->buf + vt_pos);
    uint16_t tbl_len = fb_read_u16(v->buf + vt_pos + 2u);
    if (vt_len < 4u || (vt_len & 1u) != 0 || vt_pos + vt_len > v->len) {
        return FB_ERR_BAD_VTABLE;
    }
    if (tbl_len < 4u || table_pos + tbl_len > v->len) {
        return FB_ERR_BAD_VTABLE;
    }

    /* Validate all raw vtable slot offsets are within table bounds */
    for (uint16_t s = 4u; s < vt_len; s += 2u) {
        uint16_t foff = fb_read_u16(v->buf + vt_pos + s);
        if (foff != 0 && (foff < 4u || foff >= tbl_len)) {
            return FB_ERR_FIELD_OOB;
        }
    }

    fb_visit_set(v, table_pos, 1u); /* mark active on DFS stack */
    v->cur_depth++;

    if (schema) {
        for (uint16_t i = 0; i < schema->field_count; i++) {
            const FbFieldSpec *spec = &schema->fields[i];
            uint16_t slot_byte = (uint16_t)(4u + 2u * spec->vtable_slot);
            if (slot_byte + 2u > vt_len) continue;
            uint16_t foff = fb_read_u16(v->buf + vt_pos + slot_byte);
            if (foff == 0) continue;
            v->fields_verified++;
            FbVerifyStatus fst = fb_dispatch_field_verify(
                v, table_pos, vt_pos, vt_len, tbl_len, table_pos + foff, spec
            );
            if (fst != FB_OK) {
                v->cur_depth--;
                return fst;
            }
        }
    }

    v->cur_depth--;
    fb_visit_set(v, table_pos, 2u); /* mark fully verified DAG node */
    return FB_OK;
}

FbVerifyStatus fb_verify_buffer(
    const uint8_t *buf,
    size_t len,
    const char expected_ident[4],
    const FbTableSchema *root_schema,
    uint32_t max_depth,
    uint32_t max_tables,
    uint32_t *out_tables_verified,
    uint32_t *out_dag_reuses
) {
    fb_verifier_init_dispatch();
    if (!buf || len < 8u) return FB_ERR_TRUNCATED;
    if (expected_ident && memcmp(buf + 4u, expected_ident, 4u) != 0) {
        return FB_ERR_BAD_IDENT;
    }

    uint32_t root_off = fb_read_u32(buf);
    if (root_off < 8u || root_off >= len) return FB_ERR_OOB_OFFSET;

    FbVerifier v;
    memset(&v, 0, sizeof(v));
    v.buf = buf;
    v.len = len;
    v.max_depth = max_depth;
    v.max_tables = max_tables;
    v.visited_cap = 128u;
    v.visited = (FbVisitEntry *)glorp_calloc(v.visited_cap, sizeof(FbVisitEntry));
    if (!v.visited) __builtin_trap();

    FbVerifyStatus st = fb_verify_table(&v, (size_t)root_off, root_schema);
    if (out_tables_verified) *out_tables_verified = v.tables_verified;
    if (out_dag_reuses) *out_dag_reuses = v.dag_reuses;
    glorp_free(v.visited);
    return st;
}
