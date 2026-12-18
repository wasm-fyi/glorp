#ifndef SSZ_HPP
#define SSZ_HPP

#include "sha256.hpp"
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

struct Checkpoint {
    uint64_t epoch;
    Bytes32 root;
};

struct BeaconBlockHeader {
    uint64_t slot;
    uint64_t proposer_index;
    Bytes32 parent_root;
    Bytes32 state_root;
    Bytes32 body_root;
};

struct AttestationData {
    uint64_t slot;
    uint64_t index;
    Bytes32 beacon_block_root;
    Checkpoint source;
    Checkpoint target;
};

struct Bitlist2048 {
    uint16_t bit_len;
    uint8_t bytes[256]; /* MSB-aligned bit storage without sentinel; encoder appends sentinel 1 bit */
};

struct Attestation {
    Bitlist2048 aggregation_bits;
    AttestationData data;
    uint8_t signature[96];
};

struct Validator {
    uint8_t pubkey[48];
    Bytes32 withdrawal_credentials;
    uint64_t effective_balance;
    bool slashed;
    uint64_t activation_eligibility_epoch;
    uint64_t activation_epoch;
    uint64_t exit_epoch;
    uint64_t withdrawable_epoch;
};

struct BeaconBlockBodySlice {
    Bytes32 randao_reveal;
    Bytes32 graffiti;
    uint64_t proposer_slashings[4]; /* fixed vector of 4 uint64 */
    Attestation *attestations;
    size_t attestation_count;
    Validator *validators;
    size_t validator_count;
};

class SszMerkleizer {
public:
    Bytes32 zero_hashes[32];
    void init();

    Bytes32 merkleize_chunks(const Bytes32 *chunks, size_t count, size_t limit) const;
    Bytes32 mix_in_length(const Bytes32 &root, uint64_t length) const;
    Bytes32 hash_u64(uint64_t v) const;
    Bytes32 hash_bool(bool b) const;
    Bytes32 hash_bytes48(const uint8_t pk[48]) const;
    Bytes32 hash_bytes96(const uint8_t sig[96]) const;

    Bytes32 hash_checkpoint(const Checkpoint &cp) const;
    Bytes32 hash_beacon_header(const BeaconBlockHeader &hdr) const;
    Bytes32 hash_attestation_data(const AttestationData &ad) const;
    Bytes32 hash_bitlist(const Bitlist2048 &bl, size_t max_bits) const;
    Bytes32 hash_attestation(const Attestation &att) const;
    Bytes32 hash_validator(const Validator &v) const;
    Bytes32 hash_block_body(const BeaconBlockBodySlice &body) const;
};

size_t ssz_encode_beacon_header(const BeaconBlockHeader &hdr, uint8_t *out, size_t cap);
bool ssz_decode_beacon_header(const uint8_t *src, size_t len, BeaconBlockHeader &out);

size_t ssz_encode_attestation(const Attestation &att, uint8_t *out, size_t cap);
bool ssz_decode_attestation(const uint8_t *src, size_t len, Attestation &out);

size_t ssz_encode_block_body(const BeaconBlockBodySlice &body, uint8_t *out, size_t cap);
bool ssz_decode_block_body(const uint8_t *src, size_t len, BeaconBlockBodySlice &out);

#endif
