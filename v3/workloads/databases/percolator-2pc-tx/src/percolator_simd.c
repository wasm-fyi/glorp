#include <stdint.h>
#include <wasm_simd128.h>

/* Vectorized relaxed-SIMD scan over lock timestamp array */
uint32_t perc_simd_count_blocking_locks(const uint32_t *lock_ts_lo, uint32_t count, uint32_t read_ts_lo) {
    v128_t v_read = wasm_i32x4_splat((int32_t)read_ts_lo);
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t v_one  = wasm_i32x4_splat(1);
    v128_t acc    = wasm_i32x4_splat(0);

    uint32_t i = 0;
    for (; i + 4u <= count; i += 4u) {
        v128_t ts = wasm_v128_load(&lock_ts_lo[i]);
        v128_t nonzero = wasm_i32x4_ne(ts, v_zero);
        v128_t le_read = wasm_u32x4_le(ts, v_read);
        v128_t mask = wasm_v128_and(nonzero, le_read);
        v128_t inc = wasm_i32x4_relaxed_laneselect(v_one, v_zero, mask);
        acc = wasm_i32x4_add(acc, inc);
    }

    uint32_t lanes[4];
    wasm_v128_store(lanes, acc);
    uint32_t total = lanes[0] + lanes[1] + lanes[2] + lanes[3];
    for (; i < count; i++) {
        if (lock_ts_lo[i] != 0u && lock_ts_lo[i] <= read_ts_lo) total++;
    }
    return total;
}

/* Relaxed-SIMD FMA checksum accumulator across committed account balances */
uint64_t perc_simd_balance_digest(const uint64_t *vals, uint32_t count) {
    v128_t vacc = wasm_f32x4_splat(0.0f);
    v128_t vweight = wasm_f32x4_make(1.0f, 1.5f, 2.25f, 3.125f);
    uint64_t h = 0x9E3779B97F4A7C15ULL;

    for (uint32_t i = 0; i + 4u <= count; i += 4u) {
        v128_t v = wasm_f32x4_make(
            (float)(vals[i] & 0xFFFFu),
            (float)(vals[i + 1u] & 0xFFFFu),
            (float)(vals[i + 2u] & 0xFFFFu),
            (float)(vals[i + 3u] & 0xFFFFu)
        );
        vacc = wasm_f32x4_relaxed_madd(v, vweight, vacc);
        h ^= (vals[i] + 0x9E3779B97F4A7C15ULL);
        h *= 0xBF58476D1CE4E5B9ULL;
        h ^= vals[i + 1u] ^ (vals[i + 2u] << 13) ^ (vals[i + 3u] >> 7);
    }
    float flanes[4];
    wasm_v128_store(flanes, vacc);
    uint32_t fbits = 0;
    for (int k = 0; k < 4; k++) {
        fbits ^= (uint32_t)flanes[k];
    }
    return h ^ ((uint64_t)fbits << 32);
}
