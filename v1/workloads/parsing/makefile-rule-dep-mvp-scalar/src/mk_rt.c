#include <stdint.h>

// Actively emits Wasm 2.0 reference-types opcode (ref.null extern / ref.is_null)
__attribute__((noinline))
uint32_t mk_wasm_reftype_check(uint32_t x) {
    __externref_t r = __builtin_wasm_ref_null_extern();
    return (__builtin_wasm_ref_is_null_extern(r) ? 1u : 0u) ^ x;
}
