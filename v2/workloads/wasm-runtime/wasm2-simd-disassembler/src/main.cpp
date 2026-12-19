#include <stdint.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "corpus.hpp"
#include "disasm.hpp"

static uint64_t simd_mix_bytes(const uint8_t* data, size_t len) {
    v128_t acc = wasm_i32x4_make(0x9E3779B9, 0x85EBCA6B, 0xC2B2AE35, 0x27D4EB2F);
    v128_t mul = wasm_i32x4_make(0x85EBCA77, 0xC2B2AE3D, 0x27D4EB2F, 0x165667B1);
    v128_t one = wasm_i32x4_splat(1);
    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(data + i);
        acc = wasm_i32x4_add(wasm_i32x4_mul(wasm_v128_xor(acc, v), mul), one);
    }
    uint64_t h = (static_cast<uint64_t>(wasm_u32x4_extract_lane(acc, 0)) << 32) ^
                  static_cast<uint64_t>(wasm_u32x4_extract_lane(acc, 1)) ^
                 (static_cast<uint64_t>(wasm_u32x4_extract_lane(acc, 2)) << 17) ^
                  static_cast<uint64_t>(wasm_u32x4_extract_lane(acc, 3));
    for (; i < len; i++) {
        h = (h ^ data[i]) * 1099511628211ULL;
    }
    return h;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    uint8_t* mod_buf = static_cast<uint8_t*>(glorp_malloc(8192));
    char* text_buf = static_cast<char*>(glorp_malloc(32768));
    if (!mod_buf || !text_buf) return 0xDEAD0001ULL;

    uint64_t acc = 0x517CC1B727220A95ULL;

    for (uint32_t rep = 0; rep < 12; rep++) {
        for (uint32_t v = 0; v < 4; v++) {
            size_t mlen = build_wasm2_corpus_module(v + rep * 4, mod_buf, 8192);
            DisasmResult dr = disassemble_wasm2_module(mod_buf, mlen, text_buf, 32768);
            if (!dr.ok || dr.total_insns == 0) {
                return 0xDEAD0002ULL | (static_cast<uint64_t>(v) << 8);
            }

            uint64_t th = XXH64(text_buf, dr.text_len, 0x9E3779B97F4A7C15ULL ^ v);
            uint64_t sh = simd_mix_bytes(reinterpret_cast<const uint8_t*>(text_buf), dr.text_len);
            acc = (acc ^ th ^ sh) * 1099511628211ULL;
            acc = (acc ^ dr.total_insns ^ (static_cast<uint64_t>(dr.text_len) << 16)) * 1099511628211ULL;

            for (size_t c = 0; c < static_cast<size_t>(InsnCat::NumCats); c++) {
                acc = (acc ^ (static_cast<uint64_t>(dr.cat_counts[c]) << (c * 3))) * 1099511628211ULL;
            }
        }
    }

    return acc;
}
