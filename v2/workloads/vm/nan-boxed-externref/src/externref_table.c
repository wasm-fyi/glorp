#include <stdint.h>

static __externref_t g_cap_extern_table[0];

int32_t extern_table_init(int32_t capacity) {
    int32_t cur = __builtin_wasm_table_size(g_cap_extern_table);
    __externref_t null_ref = __builtin_wasm_ref_null_extern();
    if (cur == 0) {
        int32_t prev = __builtin_wasm_table_grow(g_cap_extern_table, null_ref, capacity);
        return prev >= 0 ? capacity : -1;
    }
    __builtin_wasm_table_fill(g_cap_extern_table, 0, null_ref, cur);
    return cur;
}

void extern_table_set_null(int32_t idx) {
    __builtin_wasm_table_set(g_cap_extern_table, idx, __builtin_wasm_ref_null_extern());
}

int32_t extern_table_is_null(int32_t idx) {
    __externref_t ref = __builtin_wasm_table_get(g_cap_extern_table, idx);
    return __builtin_wasm_ref_is_null_extern(ref);
}

void extern_table_copy(int32_t dst, int32_t src, int32_t len) {
    __builtin_wasm_table_copy(g_cap_extern_table, g_cap_extern_table, dst, src, len);
}

int32_t extern_table_size(void) {
    return __builtin_wasm_table_size(g_cap_extern_table);
}
