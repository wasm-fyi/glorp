#include "flexbuffers.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>
#include <wasm_simd128.h>

namespace {

inline uint64_t read_u64_le(const uint8_t *p, uint32_t width) {
    switch (width) {
        case 1: return p[0];
        case 2: return (uint64_t)p[0] | ((uint64_t)p[1] << 8);
        case 4: {
            uint32_t v;
            __builtin_memcpy(&v, p, 4);
            return v;
        }
        case 8: {
            uint64_t v;
            __builtin_memcpy(&v, p, 8);
            return v;
        }
        default: return 0;
    }
}

inline int64_t read_i64_le(const uint8_t *p, uint32_t width) {
    switch (width) {
        case 1: return (int8_t)p[0];
        case 2: {
            int16_t v;
            __builtin_memcpy(&v, p, 2);
            return v;
        }
        case 4: {
            int32_t v;
            __builtin_memcpy(&v, p, 4);
            return v;
        }
        case 8: {
            int64_t v;
            __builtin_memcpy(&v, p, 8);
            return v;
        }
        default: return 0;
    }
}

inline double read_f64_le(const uint8_t *p, uint32_t width) {
    if (width == 4) {
        float f;
        __builtin_memcpy(&f, p, 4);
        return (double)f;
    }
    double d;
    __builtin_memcpy(&d, p, 8);
    return d;
}

inline BitWidth width_u(uint64_t u) {
    if (u <= 0xFFULL) return WIDTH_8;
    if (u <= 0xFFFFULL) return WIDTH_16;
    if (u <= 0xFFFFFFFFULL) return WIDTH_32;
    return WIDTH_64;
}

inline BitWidth width_i(int64_t i) {
    if (i >= -128 && i <= 127) return WIDTH_8;
    if (i >= -32768 && i <= 32767) return WIDTH_16;
    if (i >= -2147483648LL && i <= 2147483647LL) return WIDTH_32;
    return WIDTH_64;
}

inline BitWidth width_f(double d) {
    float f = (float)d;
    if ((double)f == d) return WIDTH_32;
    return WIDTH_64;
}

inline int fast_strcmp(const char *a, const char *b) {
    /* simd128 accelerated 16-byte chunk compare when safe, scalar tail */
    size_t i = 0;
    while (true) {
        unsigned char ca = (unsigned char)a[i];
        unsigned char cb = (unsigned char)b[i];
        if (ca != cb) return (int)ca - (int)cb;
        if (ca == 0) return 0;
        i++;
    }
}

inline bool simd_eq_bytes(const char *a, const char *b, uint32_t len) {
    uint32_t i = 0;
    while (i + 16 <= len) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        if (wasm_i8x16_bitmask(wasm_i8x16_eq(va, vb)) != 0xFFFF) {
            return false;
        }
        i += 16;
    }
    while (i < len) {
        if (a[i] != b[i]) return false;
        i++;
    }
    return true;
}

} /* namespace */

void FlexBuilder::init(uint32_t initial_cap) {
    cap = initial_cap;
    size = 0;
    buf = (uint8_t *)glorp_malloc(cap);

    key_mask = 2047; /* 2048 slots */
    key_table = (KeyEntry *)glorp_calloc(key_mask + 1, sizeof(KeyEntry));
    dedup_hits = 0;

    stack_cap = 2048;
    stack_len = 0;
    stack = (StackItem *)glorp_malloc(stack_cap * sizeof(StackItem));
}

void FlexBuilder::reset() {
    size = 0;
    stack_len = 0;
    dedup_hits = 0;
    __builtin_memset(key_table, 0, (key_mask + 1) * sizeof(KeyEntry));
}

void FlexBuilder::ensure_buf(uint32_t extra) {
    if (size + extra <= cap) return;
    uint32_t ncap = cap * 2;
    while (ncap < size + extra) ncap *= 2;
    buf = (uint8_t *)glorp_realloc(buf, ncap);
    cap = ncap;
}

void FlexBuilder::ensure_stack(uint32_t extra) {
    if (stack_len + extra <= stack_cap) return;
    uint32_t ncap = stack_cap * 2;
    while (ncap < stack_len + extra) ncap *= 2;
    stack = (StackItem *)glorp_realloc(stack, ncap * sizeof(StackItem));
    stack_cap = ncap;
}

void FlexBuilder::align_to(uint32_t align) {
    uint32_t rem = size & (align - 1);
    if (rem != 0) {
        uint32_t pad = align - rem;
        ensure_buf(pad);
        __builtin_memset(buf + size, 0, pad);
        size += pad;
    }
}

void FlexBuilder::write_bytes(const void *src, uint32_t len) {
    ensure_buf(len);
    if (len > 0) {
        __builtin_memcpy(buf + size, src, len);
        size += len;
    }
}

void FlexBuilder::write_u64_width(uint64_t v, uint32_t width) {
    ensure_buf(width);
    if (width == 1) {
        buf[size++] = (uint8_t)v;
    } else if (width == 2) {
        uint16_t x = (uint16_t)v;
        __builtin_memcpy(buf + size, &x, 2);
        size += 2;
    } else if (width == 4) {
        uint32_t x = (uint32_t)v;
        __builtin_memcpy(buf + size, &x, 4);
        size += 4;
    } else {
        __builtin_memcpy(buf + size, &v, 8);
        size += 8;
    }
}

void FlexBuilder::write_i64_width(int64_t v, uint32_t width) {
    write_u64_width((uint64_t)v, width);
}

void FlexBuilder::write_double_width(double d, uint32_t width) {
    ensure_buf(width);
    if (width == 4) {
        float f = (float)d;
        __builtin_memcpy(buf + size, &f, 4);
        size += 4;
    } else {
        __builtin_memcpy(buf + size, &d, 8);
        size += 8;
    }
}

uint32_t FlexBuilder::intern_key(const char *k, uint32_t len) {
    uint32_t h = XXH32(k, len, 0x9E3779B9u);
    uint32_t slot = h & key_mask;
    while (key_table[slot].used) {
        if (key_table[slot].hash == h && key_table[slot].len == len &&
            simd_eq_bytes((const char *)(buf + key_table[slot].offset), k, len)) {
            dedup_hits++;
            return key_table[slot].offset;
        }
        slot = (slot + 1) & key_mask;
    }
    uint32_t off = size;
    write_bytes(k, len);
    uint8_t nul = 0;
    write_bytes(&nul, 1);
    key_table[slot] = KeyEntry{h, off, len, true};
    return off;
}

void FlexBuilder::put_null(uint32_t key_off) {
    ensure_stack(1);
    FlexValue v{};
    v.type = FBT_NULL;
    v.min_width = WIDTH_8;
    v.val.u = 0;
    stack[stack_len++] = StackItem{v, key_off};
}

void FlexBuilder::put_bool(bool b, uint32_t key_off) {
    ensure_stack(1);
    FlexValue v{};
    v.type = FBT_BOOL;
    v.min_width = WIDTH_8;
    v.val.u = b ? 1u : 0u;
    stack[stack_len++] = StackItem{v, key_off};
}

void FlexBuilder::put_int(int64_t iv, uint32_t key_off) {
    ensure_stack(1);
    FlexValue v{};
    v.type = FBT_INT;
    v.min_width = width_i(iv);
    v.val.i = iv;
    stack[stack_len++] = StackItem{v, key_off};
}

void FlexBuilder::put_uint(uint64_t uv, uint32_t key_off) {
    ensure_stack(1);
    FlexValue v{};
    v.type = FBT_UINT;
    v.min_width = width_u(uv);
    v.val.u = uv;
    stack[stack_len++] = StackItem{v, key_off};
}

void FlexBuilder::put_double(double d, uint32_t key_off) {
    ensure_stack(1);
    FlexValue v{};
    v.type = FBT_FLOAT;
    v.min_width = width_f(d);
    v.val.d = d;
    stack[stack_len++] = StackItem{v, key_off};
}

void FlexBuilder::put_string(const char *s, uint32_t len, uint32_t key_off) {
    BitWidth len_bw = width_u(len);
    uint32_t bw = bw_bytes(len_bw);
    align_to(bw);
    write_u64_width(len, bw);
    uint32_t str_off = size;
    write_bytes(s, len);
    uint8_t nul = 0;
    write_bytes(&nul, 1);

    ensure_stack(1);
    FlexValue v{};
    v.type = FBT_STRING;
    v.min_width = len_bw;
    v.val.u = str_off;
    stack[stack_len++] = StackItem{v, key_off};
}

uint32_t FlexBuilder::start_vector() {
    return stack_len;
}

uint32_t FlexBuilder::start_map() {
    return stack_len;
}

BitWidth FlexBuilder::elem_width(const FlexValue &v, uint32_t elem_pos) const {
    if (v.type == FBT_INT || v.type == FBT_UINT || v.type == FBT_FLOAT || v.type == FBT_BOOL || v.type == FBT_NULL) {
        return v.min_width;
    }
    uint64_t rel = (uint64_t)(elem_pos - (uint32_t)v.val.u);
    return width_u(rel);
}

void FlexBuilder::write_any(const StackItem &item, uint32_t byte_width) {
    const FlexValue &v = item.v;
    switch (v.type) {
        case FBT_NULL:
        case FBT_BOOL:
        case FBT_UINT:
            write_u64_width(v.val.u, byte_width);
            break;
        case FBT_INT:
            write_i64_width(v.val.i, byte_width);
            break;
        case FBT_FLOAT:
            write_double_width(v.val.d, byte_width);
            break;
        default: {
            uint64_t rel = (uint64_t)(size - (uint32_t)v.val.u);
            write_u64_width(rel, byte_width);
            break;
        }
    }
}

FlexValue FlexBuilder::create_vector_core(uint32_t start_idx, uint32_t count, bool typed, bool fixed, const FlexValue *keys_vec) {
    BitWidth bw = width_u(count);
    uint32_t prefix_elems = fixed ? 0u : 1u;
    if (keys_vec) {
        prefix_elems += 2u;
        BitWidth kbw = elem_width(*keys_vec, size);
        if (kbw > bw) bw = kbw;
    }

    FlexType vec_type = FBT_VECTOR;
    if (typed && count > 0) {
        vec_type = stack[start_idx].v.type;
        if (vec_type == FBT_INT) vec_type = FBT_VECTOR_INT;
        else if (vec_type == FBT_UINT) vec_type = FBT_VECTOR_UINT;
        else if (vec_type == FBT_FLOAT) vec_type = FBT_VECTOR_FLOAT;
        else if (vec_type == FBT_KEY) vec_type = FBT_VECTOR_KEY;
        else typed = false;
    } else {
        typed = false;
    }

    if (keys_vec) vec_type = FBT_MAP;

    /* Compute minimum uniform slot bit-width across all elements */
    uint32_t byte_w = bw_bytes(bw);
    for (;;) {
        uint32_t aligned_base = (size + (byte_w - 1)) & ~(byte_w - 1);
        uint32_t vec_data_off = aligned_base + prefix_elems * byte_w;
        BitWidth needed = bw;
        for (uint32_t i = 0; i < count; i++) {
            BitWidth eb = elem_width(stack[start_idx + i].v, vec_data_off + i * byte_w);
            if (eb > needed) needed = eb;
        }
        if (keys_vec) {
            BitWidth kb = elem_width(*keys_vec, aligned_base);
            if (kb > needed) needed = kb;
        }
        if (needed == bw) break;
        bw = needed;
        byte_w = bw_bytes(bw);
    }

    align_to(byte_w);
    if (keys_vec) {
        StackItem ki{*keys_vec, 0};
        write_any(ki, byte_w);
        write_u64_width(bw_bytes(keys_vec->min_width), byte_w);
    }
    if (!fixed) {
        write_u64_width(count, byte_w);
    }
    uint32_t vec_off = size;
    for (uint32_t i = 0; i < count; i++) {
        write_any(stack[start_idx + i], byte_w);
    }
    if (!typed && !keys_vec) {
        for (uint32_t i = 0; i < count; i++) {
            uint8_t pt = pack_type(stack[start_idx + i].v.type, stack[start_idx + i].v.min_width);
            write_bytes(&pt, 1);
        }
    } else if (keys_vec) {
        for (uint32_t i = 0; i < count; i++) {
            uint8_t pt = pack_type(stack[start_idx + i].v.type, stack[start_idx + i].v.min_width);
            write_bytes(&pt, 1);
        }
    }

    FlexValue out{};
    out.type = vec_type;
    out.min_width = bw;
    out.val.u = vec_off;
    return out;
}

void FlexBuilder::end_vector(uint32_t start_idx, uint32_t key_off) {
    uint32_t count = stack_len - start_idx;
    bool homogeneous = (count > 0);
    FlexType first_t = homogeneous ? stack[start_idx].v.type : FBT_NULL;
    if (first_t != FBT_INT && first_t != FBT_UINT && first_t != FBT_FLOAT && first_t != FBT_KEY) {
        homogeneous = false;
    } else {
        bool has_signed = (first_t == FBT_INT);
        bool can_promote_signed = (first_t == FBT_INT || (first_t == FBT_UINT && stack[start_idx].v.val.u <= (uint64_t)INT64_MAX));
        for (uint32_t i = 1; i < count; i++) {
            FlexType ct = stack[start_idx + i].v.type;
            if (ct == first_t) continue;
            if ((first_t == FBT_INT || first_t == FBT_UINT) && (ct == FBT_INT || ct == FBT_UINT) && can_promote_signed) {
                if (ct == FBT_INT) has_signed = true;
                if (ct == FBT_UINT && stack[start_idx + i].v.val.u > (uint64_t)INT64_MAX) {
                    can_promote_signed = false;
                    homogeneous = false;
                    break;
                }
            } else {
                homogeneous = false;
                break;
            }
        }
        if (homogeneous && has_signed) {
            for (uint32_t i = 0; i < count; i++) {
                if (stack[start_idx + i].v.type == FBT_UINT) {
                    int64_t sv = (int64_t)stack[start_idx + i].v.val.u;
                    stack[start_idx + i].v.type = FBT_INT;
                    stack[start_idx + i].v.val.i = sv;
                    stack[start_idx + i].v.min_width = width_i(sv);
                }
            }
        }
    }
    FlexValue vec = create_vector_core(start_idx, count, homogeneous, false, nullptr);
    stack_len = start_idx;
    ensure_stack(1);
    stack[stack_len++] = StackItem{vec, key_off};
}

void FlexBuilder::end_map(uint32_t start_idx, uint32_t key_off) {
    uint32_t count = stack_len - start_idx;
    /* Sort map entries lexicographically by interned key string for O(log N) binary search */
    for (uint32_t i = 1; i < count; i++) {
        StackItem tmp = stack[start_idx + i];
        const char *k_i = (const char *)(buf + tmp.key_off);
        uint32_t j = i;
        while (j > 0) {
            const char *k_prev = (const char *)(buf + stack[start_idx + j - 1].key_off);
            if (fast_strcmp(k_prev, k_i) <= 0) break;
            stack[start_idx + j] = stack[start_idx + j - 1];
            j--;
        }
        stack[start_idx + j] = tmp;
    }

    /* Emit temporary key FlexValues on stack, encode FBT_VECTOR_KEY, then encode FBT_MAP */
    ensure_stack(count);
    uint32_t keys_start = stack_len;
    for (uint32_t i = 0; i < count; i++) {
        FlexValue kv{};
        kv.type = FBT_KEY;
        kv.min_width = WIDTH_8;
        kv.val.u = stack[start_idx + i].key_off;
        stack[stack_len++] = StackItem{kv, 0};
    }
    FlexValue keys_vec = create_vector_core(keys_start, count, true, false, nullptr);
    stack_len = keys_start;

    FlexValue map_val = create_vector_core(start_idx, count, false, false, &keys_vec);
    stack_len = start_idx;
    ensure_stack(1);
    stack[stack_len++] = StackItem{map_val, key_off};
}

void FlexBuilder::finish() {
    if (stack_len == 0) return;
    StackItem root = stack[0];
    uint32_t bw = bw_bytes(elem_width(root.v, size));
    align_to(bw);
    write_any(root, bw);
    uint8_t pt = pack_type(root.v.type, root.v.min_width);
    write_bytes(&pt, 1);
    uint8_t rw = (uint8_t)bw;
    write_bytes(&rw, 1);
    stack_len = 0;
}

/* ==================== Zero-Copy FlexRef Reader ==================== */

FlexRef FlexRef::from_buffer(const uint8_t *buf, uint32_t len) {
    if (len < 3) return FlexRef{nullptr, 1, 1, FBT_NULL};
    uint8_t byte_w = buf[len - 1];
    uint8_t pt = buf[len - 2];
    uint32_t root_off = len - 2 - byte_w;
    FlexRef r;
    r.data = buf + root_off;
    r.parent_width = byte_w;
    r.type = (FlexType)(pt >> 2);
    r.byte_width = bw_bytes((BitWidth)(pt & 3));
    return r;
}

const uint8_t *FlexRef::indirect() const {
    uint64_t rel = read_u64_le(data, parent_width);
    return data - rel;
}

bool FlexRef::as_bool() const {
    if (type == FBT_BOOL) return read_u64_le(data, parent_width) != 0;
    return as_int64() != 0;
}

int64_t FlexRef::as_int64() const {
    if (type == FBT_INT) return read_i64_le(data, parent_width);
    if (type == FBT_UINT) return (int64_t)read_u64_le(data, parent_width);
    if (type == FBT_INDIRECT_INT) return read_i64_le(indirect(), byte_width);
    if (type == FBT_INDIRECT_UINT) return (int64_t)read_u64_le(indirect(), byte_width);
    if (type == FBT_FLOAT || type == FBT_INDIRECT_FLOAT) return (int64_t)as_double();
    return 0;
}

uint64_t FlexRef::as_uint64() const {
    if (type == FBT_UINT) return read_u64_le(data, parent_width);
    if (type == FBT_INT) return (uint64_t)read_i64_le(data, parent_width);
    if (type == FBT_INDIRECT_UINT) return read_u64_le(indirect(), byte_width);
    if (type == FBT_INDIRECT_INT) return (uint64_t)read_i64_le(indirect(), byte_width);
    return 0;
}

double FlexRef::as_double() const {
    if (type == FBT_FLOAT) return read_f64_le(data, parent_width);
    if (type == FBT_INDIRECT_FLOAT) return read_f64_le(indirect(), byte_width);
    if (type == FBT_INT || type == FBT_INDIRECT_INT) return (double)as_int64();
    if (type == FBT_UINT || type == FBT_INDIRECT_UINT) return (double)as_uint64();
    return 0.0;
}

const char *FlexRef::as_str(uint32_t *out_len) const {
    const uint8_t *p = indirect();
    if (type == FBT_KEY) {
        uint32_t l = 0;
        while (p[l] != 0) l++;
        if (out_len) *out_len = l;
        return (const char *)p;
    }
    if (type == FBT_STRING) {
        uint32_t l = (uint32_t)read_u64_le(p - byte_width, byte_width);
        if (out_len) *out_len = l;
        return (const char *)p;
    }
    if (out_len) *out_len = 0;
    return "";
}

uint32_t FlexRef::vec_len() const {
    const uint8_t *p = indirect();
    return (uint32_t)read_u64_le(p - byte_width, byte_width);
}

FlexRef FlexRef::vec_get(uint32_t idx) const {
    const uint8_t *p = indirect();
    uint32_t len = (uint32_t)read_u64_le(p - byte_width, byte_width);
    if (idx >= len) return FlexRef{nullptr, 1, 1, FBT_NULL};
    const uint8_t *elem_ptr = p + idx * byte_width;
    if (is_typed_vector(type)) {
        return FlexRef{elem_ptr, byte_width, 1, typed_vector_elem_type(type)};
    }
    uint8_t pt = p[len * byte_width + idx];
    return FlexRef{elem_ptr, byte_width, bw_bytes((BitWidth)(pt & 3)), (FlexType)(pt >> 2)};
}

uint32_t FlexRef::map_len() const {
    return vec_len();
}

FlexRef FlexRef::map_keys() const {
    const uint8_t *p = indirect();
    const uint8_t *keys_meta = p - byte_width * 3;
    uint64_t rel = read_u64_le(keys_meta, byte_width);
    uint32_t kbw = (uint32_t)read_u64_le(keys_meta + byte_width, byte_width);
    (void)kbw;
    return FlexRef{keys_meta, byte_width, bw_bytes(width_to_bw((uint32_t)read_u64_le(keys_meta + byte_width, byte_width))), FBT_VECTOR_KEY};
    (void)rel;
}

FlexRef FlexRef::map_values() const {
    return FlexRef{data, parent_width, byte_width, FBT_VECTOR};
}

FlexRef FlexRef::map_get(const char *key, uint32_t key_len) const {
    const uint8_t *p = indirect();
    uint32_t len = (uint32_t)read_u64_le(p - byte_width, byte_width);
    FlexRef keys = map_keys();
    const uint8_t *keys_data = keys.indirect();
    uint32_t k_bw = keys.byte_width;

    /* Binary search over sorted key vector */
    int32_t lo = 0;
    int32_t hi = (int32_t)len - 1;
    while (lo <= hi) {
        int32_t mid = lo + ((hi - lo) >> 1);
        const uint8_t *kslot = keys_data + (uint32_t)mid * k_bw;
        const char *kstr = (const char *)(kslot - read_u64_le(kslot, k_bw));
        int cmp = fast_strcmp(kstr, key);
        if (cmp == 0 && kstr[key_len] == '\0') {
            return map_values().vec_get((uint32_t)mid);
        }
        if (cmp < 0) lo = mid + 1;
        else hi = mid - 1;
    }
    return FlexRef{nullptr, 1, 1, FBT_NULL};
}
