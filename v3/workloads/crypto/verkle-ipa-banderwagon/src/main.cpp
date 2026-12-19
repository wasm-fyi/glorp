#include "ipa.hpp"
#include "barycentric.hpp"
#include "banderwagon.hpp"
#include "glorp_shim.h"
#include <stdint.h>
#include <string.h>

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

__attribute__((import_module("ipa_hints"), import_name("ipa_scan_domain_hits")))
extern "C" int32_t ipa_scan_domain_hits(const uint8_t *mask_ptr, int32_t n, int32_t *out_idx_ptr);

using namespace verkle;

static uint64_t mix64(uint64_t h, uint64_t v) {
    return (h ^ v) * 1099511628211ULL;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Point *crs_g = new Point[DOMAIN_SIZE];
    Point q_pt;
    derive_crs_generators(crs_g, DOMAIN_SIZE, q_pt);

    BarycentricPrecomp pre;
    barycentric_init(pre);

    uint64_t acc = 0x5645524b4c453330ULL;

    // 1. Curve & serialization round-trip self-test
    Point g = point_generator();
    if (!point_is_on_curve(g)) return 0xdead0001ULL;
    Point g2 = point_dbl(g);
    Point g_plus_g = point_add(g, g);
    if (!point_eq(g2, g_plus_g)) return 0xdead0002ULL;
    uint8_t ser[32];
    point_serialize(g2, ser);
    Point g2_dec;
    if (!point_deserialize(ser, g2_dec)) return 0xdead0003ULL;
    // Banderwagon map_to_field must match for P and P + (0,-1)
    Fp mf1 = point_map_to_field(g2);
    Fp mf2 = point_map_to_field(g2_dec);
    if (!fp_eq(mf1, mf2)) return 0xdead0004ULL;

    // 2. Construct 6 sparse Verkle trie node polynomials (256 children each)
    constexpr size_t NUM_OPENINGS = 6;
    Fr (*polys)[DOMAIN_SIZE] = new Fr[NUM_OPENINGS][DOMAIN_SIZE];
    uint8_t mask[DOMAIN_SIZE];
    memset(mask, 0, sizeof(mask));

    static constexpr uint8_t HIT_INDICES[NUM_OPENINGS] = { 3, 19, 64, 127, 200, 251 };
    for (size_t i = 0; i < NUM_OPENINGS; i++) {
        mask[HIT_INDICES[i]] = 1;
        for (size_t k = 0; k < DOMAIN_SIZE; k++) {
            // Deterministic sparse Verkle leaf/extension commitments
            if ((k % 7) == (i % 7) || k == HIT_INDICES[i]) {
                uint64_t v = (uint64_t)(i + 1) * 1000003ULL + (uint64_t)k * 65537ULL + 17ULL;
                polys[i][k] = fr_from_u64(v);
            } else {
                polys[i][k] = fr_zero();
            }
        }
    }

    int32_t scanned_idx[DOMAIN_SIZE];
    int32_t hit_cnt = ipa_scan_domain_hits(mask, (int32_t)DOMAIN_SIZE, scanned_idx);
    if (hit_cnt != (int32_t)NUM_OPENINGS) return 0xdead0005ULL;

    VerkleOpening openings[NUM_OPENINGS];
    for (size_t i = 0; i < NUM_OPENINGS; i++) {
        uint8_t z = (uint8_t)scanned_idx[i];
        openings[i].commitment = point_msm(crs_g, polys[i], DOMAIN_SIZE);
        openings[i].z_idx = z;
        openings[i].y_val = polys[i][z];
    }

    // 3. Verify barycentric division identity on polynomial 0
    Fr quot0[DOMAIN_SIZE];
    barycentric_divide_on_domain(pre, polys[0], openings[0].z_idx, quot0);
    Fr t_probe = fr_from_u64(999983ULL);
    Fr f_t = barycentric_eval_outside(pre, polys[0], t_probe);
    Fr q_t = barycentric_eval_outside(pre, quot0, t_probe);
    Fr lhs_id = fr_mul(q_t, fr_sub(t_probe, fr_from_u64(openings[0].z_idx)));
    Fr rhs_id = fr_sub(f_t, openings[0].y_val);
    if (!fr_eq(lhs_id, rhs_id)) return 0xdead0006ULL;

    // 4. Prove & Verify full Verkle IPA multiproof (8 halving rounds)
    VerkleMultiproof proof = verkle_multiproof_prove(pre, crs_g, q_pt, polys, openings, NUM_OPENINGS);
    if (!verkle_multiproof_verify(pre, crs_g, q_pt, openings, NUM_OPENINGS, proof)) {
        return 0xdead0007ULL;
    }

    uint64_t a0_raw[4];
    fr_to_le_bytes(proof.ipa.a0, ser);
    memcpy(a0_raw, ser, 32);
    for (int i = 0; i < 4; i++) acc = mix64(acc, a0_raw[i]);
    uint64_t mf_raw[4];
    fp_to_raw(point_map_to_field(proof.D), mf_raw);
    for (int i = 0; i < 4; i++) acc = mix64(acc, mf_raw[i]);

    // 5. Negative security checks: tamper opening value & tamper L_0
    VerkleOpening bad_openings[NUM_OPENINGS];
    memcpy(bad_openings, openings, sizeof(openings));
    bad_openings[2].y_val = fr_add(bad_openings[2].y_val, fr_one());
    if (verkle_multiproof_verify(pre, crs_g, q_pt, bad_openings, NUM_OPENINGS, proof)) {
        return 0xdead0008ULL;
    }
    acc = mix64(acc, 0xbad1ULL);

    VerkleMultiproof bad_proof = proof;
    bad_proof.ipa.L[0] = point_add(bad_proof.ipa.L[0], g);
    if (verkle_multiproof_verify(pre, crs_g, q_pt, openings, NUM_OPENINGS, bad_proof)) {
        return 0xdead0009ULL;
    }
    acc = mix64(acc, 0xbad2ULL);

    delete[] polys;
    delete[] crs_g;
    return acc;
}
