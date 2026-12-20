#include "ssz.hpp"
#include "sha256.hpp"
#include "glorp_shim.h"
#include <string.h>

static bool verify_vectors(const SszMerkleizer &mk) {
    /* 1. FIPS 180-4 SHA-256("abc") */
    uint8_t digest[32];
    sha256_hash((const uint8_t *)"abc", 3, digest);
    static const uint8_t exp_abc[32] = {
        0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea,
        0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
        0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c,
        0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad
    };
    if (memcmp(digest, exp_abc, 32) != 0) return false;

    /* 2. BeaconBlockHeader zero-value round-trip */
    BeaconBlockHeader hdr;
    memset(&hdr, 0, sizeof(hdr));
    hdr.slot = 8192000ULL;
    hdr.proposer_index = 4242ULL;
    uint8_t hbuf[112];
    if (ssz_encode_beacon_header(hdr, hbuf, sizeof(hbuf)) != 112) return false;
    BeaconBlockHeader dec;
    if (!ssz_decode_beacon_header(hbuf, sizeof(hbuf), dec)) return false;
    if (dec.slot != hdr.slot || dec.proposer_index != hdr.proposer_index) return false;
    Bytes32 r1 = mk.hash_beacon_header(hdr);
    Bytes32 r2 = mk.hash_beacon_header(dec);
    if (memcmp(r1.b, r2.b, 32) != 0) return false;

    /* 3. Invalid non-canonical offset table / missing sentinel bitlist must fail */
    uint8_t bad_att[232];
    memset(bad_att, 0, sizeof(bad_att));
    bad_att[0] = 0xE0; /* wrong offset (224 instead of 228) */
    bad_att[228] = 0x01;
    Attestation dummy;
    if (ssz_decode_attestation(bad_att, 229, dummy)) return false;

    bad_att[0] = 228;
    bad_att[228] = 0x00; /* missing bitlist sentinel bit */
    if (ssz_decode_attestation(bad_att, 229, dummy)) return false;

    return true;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    SszMerkleizer mk;
    mk.init();

    if (!verify_vectors(mk)) return 0;

    uint64_t checksum = glorp_fnv1a64_init();
    uint64_t rng = 0x53535a5f45544832ULL;

    static uint8_t wire_a[32768];
    static uint8_t wire_b[32768];
    static Attestation atts[8];
    static Validator vals[12];

    for (uint32_t round = 0; round < 64; round++) {
        glorp_heap_reset();

        size_t att_cnt = 2u + (round % 6u);
        size_t val_cnt = 3u + (round % 9u);

        for (size_t i = 0; i < att_cnt; i++) {
            Attestation &a = atts[i];
            memset(&a, 0, sizeof(a));
            uint16_t nbits = (uint16_t)(17u + ((round * 29u + i * 53u) % 240u));
            a.aggregation_bits.bit_len = nbits;
            size_t nbytes = (nbits + 7u) / 8u;
            for (size_t b = 0; b < nbytes; b++) {
                a.aggregation_bits.bytes[b] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
            }
            if ((nbits % 8u) != 0) {
                a.aggregation_bits.bytes[nbytes - 1] &= (uint8_t)((1u << (nbits % 8u)) - 1u);
            }

            a.data.slot = 9100000ULL + round * 32ULL + i;
            a.data.index = i;
            a.data.source.epoch = 284374ULL + round;
            a.data.target.epoch = 284375ULL + round;
            for (int k = 0; k < 32; k++) {
                a.data.beacon_block_root.b[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
                a.data.source.root.b[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
                a.data.target.root.b[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
            }
            for (int k = 0; k < 96; k++) {
                a.signature[k] = (uint8_t)((glorp_splitmix64(&rng) + k) & 0xffu);
            }
        }

        for (size_t i = 0; i < val_cnt; i++) {
            Validator &v = vals[i];
            for (int k = 0; k < 48; k++) v.pubkey[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
            for (int k = 0; k < 32; k++) v.withdrawal_credentials.b[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
            v.effective_balance = 32000000000ULL;
            v.slashed = ((round + i) % 13u == 0u);
            v.activation_eligibility_epoch = 1000ULL + i;
            v.activation_epoch = 1008ULL + i;
            v.exit_epoch = 0xffffffffffffffffULL;
            v.withdrawable_epoch = 0xffffffffffffffffULL;
        }

        BeaconBlockBodySlice body;
        for (int k = 0; k < 32; k++) {
            body.randao_reveal.b[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
            body.graffiti.b[k] = (uint8_t)(glorp_splitmix64(&rng) & 0xffu);
        }
        for (int k = 0; k < 4; k++) body.proposer_slashings[k] = glorp_splitmix64(&rng);
        body.attestations = atts;
        body.attestation_count = att_cnt;
        body.validators = vals;
        body.validator_count = val_cnt;

        size_t len_a = ssz_encode_block_body(body, wire_a, sizeof(wire_a));
        if (len_a == 0) return 0;

        BeaconBlockBodySlice decoded;
        if (!ssz_decode_block_body(wire_a, len_a, decoded)) return 0;
        if (decoded.attestation_count != att_cnt || decoded.validator_count != val_cnt) return 0;

        size_t len_b = ssz_encode_block_body(decoded, wire_b, sizeof(wire_b));
        if (len_b != len_a || memcmp(wire_a, wire_b, len_a) != 0) return 0;

        Bytes32 body_root = mk.hash_block_body(decoded);
        BeaconBlockHeader hdr;
        hdr.slot = 9100000ULL + round;
        hdr.proposer_index = (round * 131ULL) % 500000ULL;
        hdr.parent_root = body.randao_reveal;
        hdr.state_root = body.graffiti;
        hdr.body_root = body_root;

        uint8_t hwire[112];
        if (ssz_encode_beacon_header(hdr, hwire, sizeof(hwire)) != 112) return 0;
        Bytes32 hdr_root = mk.hash_beacon_header(hdr);

        checksum = glorp_fnv1a64_bytes(checksum, wire_b, len_b);
        checksum = glorp_fnv1a64_bytes(checksum, hwire, 112);
        checksum = glorp_fnv1a64_bytes(checksum, hdr_root.b, 32);
    }

    return checksum;
}
