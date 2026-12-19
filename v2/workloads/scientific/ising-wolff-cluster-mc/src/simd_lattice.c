#include <wasm_simd128.h>
#include <stdint.h>

void simd_measure_mag_energy(const int8_t *spins, int L, int32_t *outMag, int32_t *outEnergy) {
    v128_t mag_acc = wasm_i32x4_splat(0);
    v128_t bond_acc = wasm_i32x4_splat(0);

    for (int y = 0; y < L; y++) {
        int row = y * L;
        int row_dn = ((y + 1 == L) ? 0 : (y + 1)) * L;
        int x = 0;
        for (; x + 16 <= L; x += 16) {
            v128_t s = wasm_v128_load(spins + row + x);
            v128_t s_dn = wasm_v128_load(spins + row_dn + x);
            int8_t rt_buf[16];
            if (x + 16 < L) {
                v128_t sr = wasm_v128_load(spins + row + x + 1);
                wasm_v128_store(rt_buf, sr);
            } else {
                for (int k = 0; k < 15; k++) rt_buf[k] = spins[row + x + 1 + k];
                rt_buf[15] = spins[row];
            }
            v128_t s_rt = wasm_v128_load(rt_buf);

            v128_t s_lo = wasm_i16x8_extend_low_i8x16(s);
            v128_t s_hi = wasm_i16x8_extend_high_i8x16(s);
            mag_acc = wasm_i32x4_add(mag_acc, wasm_i32x4_extadd_pairwise_i16x8(wasm_i16x8_add(s_lo, s_hi)));

            v128_t dn_lo = wasm_i16x8_extend_low_i8x16(s_dn);
            v128_t dn_hi = wasm_i16x8_extend_high_i8x16(s_dn);
            v128_t rt_lo = wasm_i16x8_extend_low_i8x16(s_rt);
            v128_t rt_hi = wasm_i16x8_extend_high_i8x16(s_rt);

            v128_t prod_lo = wasm_i16x8_mul(s_lo, wasm_i16x8_add(dn_lo, rt_lo));
            v128_t prod_hi = wasm_i16x8_mul(s_hi, wasm_i16x8_add(dn_hi, rt_hi));
            bond_acc = wasm_i32x4_add(bond_acc, wasm_i32x4_extadd_pairwise_i16x8(prod_lo));
            bond_acc = wasm_i32x4_add(bond_acc, wasm_i32x4_extadd_pairwise_i16x8(prod_hi));
        }
    }

    *outMag = wasm_i32x4_extract_lane(mag_acc, 0)
            + wasm_i32x4_extract_lane(mag_acc, 1)
            + wasm_i32x4_extract_lane(mag_acc, 2)
            + wasm_i32x4_extract_lane(mag_acc, 3);
    int32_t bond = wasm_i32x4_extract_lane(bond_acc, 0)
                 + wasm_i32x4_extract_lane(bond_acc, 1)
                 + wasm_i32x4_extract_lane(bond_acc, 2)
                 + wasm_i32x4_extract_lane(bond_acc, 3);
    *outEnergy = -bond;
}

uint64_t simd_hash_spins(const int8_t *spins, int nSpins, uint64_t seed) {
    v128_t acc = wasm_i64x2_make(seed, seed ^ 0x9E3779B97F4A7C15ULL);
    const v128_t mult = wasm_i64x2_make(0xBF58476D1CE4E5B9ULL, 0x94D049BB133111EBULL);
    for (int i = 0; i + 16 <= nSpins; i += 16) {
        v128_t v = wasm_v128_load(spins + i);
        acc = wasm_v128_xor(acc, v);
        uint64_t lo = (uint64_t)wasm_i64x2_extract_lane(acc, 0) * 0xBF58476D1CE4E5B9ULL;
        uint64_t hi = (uint64_t)wasm_i64x2_extract_lane(acc, 1) * 0x94D049BB133111EBULL;
        lo ^= lo >> 31;
        hi ^= hi >> 29;
        acc = wasm_i64x2_make(lo ^ hi, hi + 0x9E3779B97F4A7C15ULL);
        (void)mult;
    }
    return (uint64_t)wasm_i64x2_extract_lane(acc, 0) ^ (uint64_t)wasm_i64x2_extract_lane(acc, 1);
}
