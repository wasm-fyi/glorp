#include "ssz.hpp"
#include "glorp_shim.h"
#include <string.h>

static inline void write_u32_le(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static inline uint32_t read_u32_le(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void write_u64_le(uint8_t *p, uint64_t v) {
    for (int i = 0; i < 8; i++) {
        p[i] = (uint8_t)((v >> (i * 8)) & 0xffu);
    }
}

static inline uint64_t read_u64_le(const uint8_t *p) {
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) {
        v |= ((uint64_t)p[i]) << (i * 8);
    }
    return v;
}

static size_t next_pow2(size_t n) {
    if (n <= 1) return 1;
    size_t p = 1;
    while (p < n) p <<= 1;
    return p;
}

void SszMerkleizer::init() {
    init_zero_hashes(zero_hashes);
}

Bytes32 SszMerkleizer::merkleize_chunks(const Bytes32 *chunks, size_t count, size_t limit) const {
    if (limit == 0) limit = count;
    size_t width = next_pow2(limit);
    if (width == 1) {
        if (count == 0) return zero_hashes[0];
        return chunks[0];
    }

    /* Iterative bottom-up Merkleization using O(count) scratch and zero_hashes for padding */
    Bytes32 *layer = (Bytes32 *)glorp_malloc(width * sizeof(Bytes32));
    if (!layer) return zero_hashes[0];
    for (size_t i = 0; i < count && i < width; i++) {
        layer[i] = chunks[i];
    }
    for (size_t i = count; i < width; i++) {
        layer[i] = zero_hashes[0];
    }

    size_t cur = width;
    while (cur > 1) {
        size_t half = cur >> 1;
        for (size_t i = 0; i < half; i++) {
            sha256_pair(layer[i * 2], layer[i * 2 + 1], layer[i]);
        }
        cur = half;
    }
    Bytes32 root = layer[0];
    glorp_free(layer);
    return root;
}

Bytes32 SszMerkleizer::mix_in_length(const Bytes32 &root, uint64_t length) const {
    Bytes32 len_chunk;
    memset(len_chunk.b, 0, 32);
    write_u64_le(len_chunk.b, length);
    Bytes32 out;
    sha256_pair(root, len_chunk, out);
    return out;
}

Bytes32 SszMerkleizer::hash_u64(uint64_t v) const {
    Bytes32 c;
    memset(c.b, 0, 32);
    write_u64_le(c.b, v);
    return c;
}

Bytes32 SszMerkleizer::hash_bool(bool b) const {
    Bytes32 c;
    memset(c.b, 0, 32);
    c.b[0] = b ? 1u : 0u;
    return c;
}

Bytes32 SszMerkleizer::hash_bytes48(const uint8_t pk[48]) const {
    Bytes32 chunks[2];
    memset(chunks, 0, sizeof(chunks));
    memcpy(chunks[0].b, pk, 32);
    memcpy(chunks[1].b, pk + 32, 16);
    return merkleize_chunks(chunks, 2, 2);
}

Bytes32 SszMerkleizer::hash_bytes96(const uint8_t sig[96]) const {
    Bytes32 chunks[3];
    memcpy(chunks[0].b, sig, 32);
    memcpy(chunks[1].b, sig + 32, 32);
    memcpy(chunks[2].b, sig + 64, 32);
    return merkleize_chunks(chunks, 3, 4);
}

Bytes32 SszMerkleizer::hash_checkpoint(const Checkpoint &cp) const {
    Bytes32 fields[2] = { hash_u64(cp.epoch), cp.root };
    return merkleize_chunks(fields, 2, 2);
}

Bytes32 SszMerkleizer::hash_beacon_header(const BeaconBlockHeader &hdr) const {
    Bytes32 fields[5] = {
        hash_u64(hdr.slot),
        hash_u64(hdr.proposer_index),
        hdr.parent_root,
        hdr.state_root,
        hdr.body_root
    };
    return merkleize_chunks(fields, 5, 8);
}

Bytes32 SszMerkleizer::hash_attestation_data(const AttestationData &ad) const {
    Bytes32 fields[5] = {
        hash_u64(ad.slot),
        hash_u64(ad.index),
        ad.beacon_block_root,
        hash_checkpoint(ad.source),
        hash_checkpoint(ad.target)
    };
    return merkleize_chunks(fields, 5, 8);
}

Bytes32 SszMerkleizer::hash_bitlist(const Bitlist2048 &bl, size_t max_bits) const {
    size_t max_chunks = (max_bits + 255) / 256;
    size_t byte_len = (bl.bit_len + 7u) / 8u;
    size_t chunk_cnt = (byte_len + 31) / 32;
    if (chunk_cnt == 0) chunk_cnt = 1;
    Bytes32 *chunks = (Bytes32 *)glorp_calloc(chunk_cnt, sizeof(Bytes32));
    if (byte_len > 0) {
        memcpy((uint8_t *)chunks, bl.bytes, byte_len);
    }
    Bytes32 root = merkleize_chunks(chunks, chunk_cnt, max_chunks);
    glorp_free(chunks);
    return mix_in_length(root, bl.bit_len);
}

Bytes32 SszMerkleizer::hash_attestation(const Attestation &att) const {
    Bytes32 fields[3] = {
        hash_bitlist(att.aggregation_bits, 2048),
        hash_attestation_data(att.data),
        hash_bytes96(att.signature)
    };
    return merkleize_chunks(fields, 3, 4);
}

Bytes32 SszMerkleizer::hash_validator(const Validator &v) const {
    Bytes32 fields[8] = {
        hash_bytes48(v.pubkey),
        v.withdrawal_credentials,
        hash_u64(v.effective_balance),
        hash_bool(v.slashed),
        hash_u64(v.activation_eligibility_epoch),
        hash_u64(v.activation_epoch),
        hash_u64(v.exit_epoch),
        hash_u64(v.withdrawable_epoch)
    };
    return merkleize_chunks(fields, 8, 8);
}

Bytes32 SszMerkleizer::hash_block_body(const BeaconBlockBodySlice &body) const {
    /* 1. proposer_slashings: Vector[uint64, 4] packs 4 * 8 = 32 bytes into 1 chunk */
    Bytes32 slash_chunk;
    for (int i = 0; i < 4; i++) {
        write_u64_le(slash_chunk.b + i * 8, body.proposer_slashings[i]);
    }

    /* 2. attestations: List[Attestation, 128] */
    Bytes32 *att_roots = (Bytes32 *)glorp_malloc((body.attestation_count > 0 ? body.attestation_count : 1) * sizeof(Bytes32));
    for (size_t i = 0; i < body.attestation_count; i++) {
        att_roots[i] = hash_attestation(body.attestations[i]);
    }
    Bytes32 att_list_root = mix_in_length(merkleize_chunks(att_roots, body.attestation_count, 128), body.attestation_count);
    glorp_free(att_roots);

    /* 3. validators: List[Validator, 64] */
    Bytes32 *val_roots = (Bytes32 *)glorp_malloc((body.validator_count > 0 ? body.validator_count : 1) * sizeof(Bytes32));
    for (size_t i = 0; i < body.validator_count; i++) {
        val_roots[i] = hash_validator(body.validators[i]);
    }
    Bytes32 val_list_root = mix_in_length(merkleize_chunks(val_roots, body.validator_count, 64), body.validator_count);
    glorp_free(val_roots);

    Bytes32 fields[5] = {
        body.randao_reveal,
        body.graffiti,
        slash_chunk,
        att_list_root,
        val_list_root
    };
    return merkleize_chunks(fields, 5, 8);
}

static size_t encode_bitlist(const Bitlist2048 &bl, uint8_t *out, size_t cap) {
    size_t bit_len = bl.bit_len;
    size_t byte_len = (bit_len / 8) + 1;
    if (byte_len > cap) return 0;
    memset(out, 0, byte_len);
    size_t data_bytes = (bit_len + 7) / 8;
    if (data_bytes > 0) memcpy(out, bl.bytes, data_bytes);
    out[bit_len / 8] |= (uint8_t)(1u << (bit_len % 8));
    return byte_len;
}

static bool decode_bitlist(const uint8_t *src, size_t len, size_t max_bits, Bitlist2048 &out) {
    if (len == 0) return false;
    uint8_t last = src[len - 1];
    if (last == 0) return false; /* sentinel 1 bit must exist in final byte */
    int top_bit = 7;
    while (top_bit > 0 && ((last >> top_bit) & 1u) == 0) {
        top_bit--;
    }
    size_t total_bits = (len - 1) * 8 + (size_t)top_bit;
    if (total_bits > max_bits) return false;

    memset(&out, 0, sizeof(out));
    out.bit_len = (uint16_t)total_bits;
    size_t data_bytes = (total_bits + 7) / 8;
    if (data_bytes > 0) {
        memcpy(out.bytes, src, data_bytes);
        if (total_bits % 8 != 0 || data_bytes == len) {
            out.bytes[total_bits / 8] &= (uint8_t)~(1u << (total_bits % 8));
        }
    }
    return true;
}

size_t ssz_encode_beacon_header(const BeaconBlockHeader &hdr, uint8_t *out, size_t cap) {
    if (cap < 112) return 0;
    write_u64_le(out + 0, hdr.slot);
    write_u64_le(out + 8, hdr.proposer_index);
    memcpy(out + 16, hdr.parent_root.b, 32);
    memcpy(out + 48, hdr.state_root.b, 32);
    memcpy(out + 80, hdr.body_root.b, 32);
    return 112;
}

bool ssz_decode_beacon_header(const uint8_t *src, size_t len, BeaconBlockHeader &out) {
    if (len != 112) return false;
    out.slot = read_u64_le(src + 0);
    out.proposer_index = read_u64_le(src + 8);
    memcpy(out.parent_root.b, src + 16, 32);
    memcpy(out.state_root.b, src + 48, 32);
    memcpy(out.body_root.b, src + 80, 32);
    return true;
}

static size_t encode_attestation_data(const AttestationData &ad, uint8_t out[128]) {
    write_u64_le(out + 0, ad.slot);
    write_u64_le(out + 8, ad.index);
    memcpy(out + 16, ad.beacon_block_root.b, 32);
    write_u64_le(out + 48, ad.source.epoch);
    memcpy(out + 56, ad.source.root.b, 32);
    write_u64_le(out + 88, ad.target.epoch);
    memcpy(out + 96, ad.target.root.b, 32);
    return 128;
}

static bool decode_attestation_data(const uint8_t src[128], AttestationData &out) {
    out.slot = read_u64_le(src + 0);
    out.index = read_u64_le(src + 8);
    memcpy(out.beacon_block_root.b, src + 16, 32);
    out.source.epoch = read_u64_le(src + 48);
    memcpy(out.source.root.b, src + 56, 32);
    out.target.epoch = read_u64_le(src + 88);
    memcpy(out.target.root.b, src + 96, 32);
    return true;
}

size_t ssz_encode_attestation(const Attestation &att, uint8_t *out, size_t cap) {
    /* Fixed size = 4 (offset of aggregation_bits) + 128 (AttestationData) + 96 (signature) = 228 */
    const size_t fixed_sz = 228;
    if (cap < fixed_sz + 1) return 0;
    write_u32_le(out + 0, (uint32_t)fixed_sz);
    encode_attestation_data(att.data, out + 4);
    memcpy(out + 132, att.signature, 96);
    size_t bl_sz = encode_bitlist(att.aggregation_bits, out + fixed_sz, cap - fixed_sz);
    if (bl_sz == 0) return 0;
    return fixed_sz + bl_sz;
}

bool ssz_decode_attestation(const uint8_t *src, size_t len, Attestation &out) {
    const size_t fixed_sz = 228;
    if (len < fixed_sz + 1) return false;
    uint32_t off0 = read_u32_le(src + 0);
    if (off0 != fixed_sz) return false;
    decode_attestation_data(src + 4, out.data);
    memcpy(out.signature, src + 132, 96);
    return decode_bitlist(src + off0, len - off0, 2048, out.aggregation_bits);
}

static size_t encode_validator(const Validator &v, uint8_t out[121]) {
    memcpy(out + 0, v.pubkey, 48);
    memcpy(out + 48, v.withdrawal_credentials.b, 32);
    write_u64_le(out + 80, v.effective_balance);
    out[88] = v.slashed ? 1u : 0u;
    write_u64_le(out + 89, v.activation_eligibility_epoch);
    write_u64_le(out + 97, v.activation_epoch);
    write_u64_le(out + 105, v.exit_epoch);
    write_u64_le(out + 113, v.withdrawable_epoch);
    return 121;
}

static bool decode_validator(const uint8_t src[121], Validator &out) {
    if (src[88] > 1u) return false; /* canonical boolean check */
    memcpy(out.pubkey, src + 0, 48);
    memcpy(out.withdrawal_credentials.b, src + 48, 32);
    out.effective_balance = read_u64_le(src + 80);
    out.slashed = (src[88] == 1u);
    out.activation_eligibility_epoch = read_u64_le(src + 89);
    out.activation_epoch = read_u64_le(src + 97);
    out.exit_epoch = read_u64_le(src + 105);
    out.withdrawable_epoch = read_u64_le(src + 113);
    return true;
}

size_t ssz_encode_block_body(const BeaconBlockBodySlice &body, uint8_t *out, size_t cap) {
    /* Fixed section: 32 (randao) + 32 (graffiti) + 32 (4*u64) + 4 (off_atts) + 4 (off_vals) = 104 */
    const size_t fixed_sz = 104;
    if (cap < fixed_sz) return 0;

    memcpy(out + 0, body.randao_reveal.b, 32);
    memcpy(out + 32, body.graffiti.b, 32);
    for (int i = 0; i < 4; i++) {
        write_u64_le(out + 64 + i * 8, body.proposer_slashings[i]);
    }

    size_t pos = fixed_sz;
    write_u32_le(out + 96, (uint32_t)pos);

    /* Variable Field 1: List[Attestation] -> 4-byte offset table + Attestation payloads */
    size_t att_table_sz = body.attestation_count * 4;
    if (pos + att_table_sz > cap) return 0;
    size_t att_base = pos;
    pos += att_table_sz;
    for (size_t i = 0; i < body.attestation_count; i++) {
        write_u32_le(out + att_base + i * 4, (uint32_t)(pos - att_base));
        size_t n = ssz_encode_attestation(body.attestations[i], out + pos, cap - pos);
        if (n == 0) return 0;
        pos += n;
    }

    /* Variable Field 2: List[Validator] (fixed element size 121 bytes, packed contiguously) */
    write_u32_le(out + 100, (uint32_t)pos);
    size_t val_sz = body.validator_count * 121;
    if (pos + val_sz > cap) return 0;
    for (size_t i = 0; i < body.validator_count; i++) {
        encode_validator(body.validators[i], out + pos);
        pos += 121;
    }

    return pos;
}

bool ssz_decode_block_body(const uint8_t *src, size_t len, BeaconBlockBodySlice &out) {
    const size_t fixed_sz = 104;
    if (len < fixed_sz) return false;

    memcpy(out.randao_reveal.b, src + 0, 32);
    memcpy(out.graffiti.b, src + 32, 32);
    for (int i = 0; i < 4; i++) {
        out.proposer_slashings[i] = read_u64_le(src + 64 + i * 8);
    }

    uint32_t off_atts = read_u32_le(src + 96);
    uint32_t off_vals = read_u32_le(src + 100);
    if (off_atts != fixed_sz || off_vals < off_atts || off_vals > len) return false;

    /* Decode List[Attestation] via 4-byte offset table */
    const uint8_t *att_buf = src + off_atts;
    size_t att_bytes = off_vals - off_atts;
    if (att_bytes == 0) {
        out.attestation_count = 0;
        out.attestations = nullptr;
    } else {
        if (att_bytes < 4) return false;
        uint32_t first_off = read_u32_le(att_buf);
        if (first_off == 0 || (first_off % 4) != 0 || first_off > att_bytes) return false;
        size_t cnt = first_off / 4;
        if (cnt > 128) return false;
        out.attestation_count = cnt;
        out.attestations = (Attestation *)glorp_malloc(cnt * sizeof(Attestation));
        if (!out.attestations) return false;

        for (size_t i = 0; i < cnt; i++) {
            uint32_t start = read_u32_le(att_buf + i * 4);
            uint32_t end = (i + 1 < cnt) ? read_u32_le(att_buf + (i + 1) * 4) : (uint32_t)att_bytes;
            if (start < first_off || end < start || end > att_bytes) return false;
            if (!ssz_decode_attestation(att_buf + start, end - start, out.attestations[i])) return false;
        }
    }

    /* Decode List[Validator] */
    const uint8_t *val_buf = src + off_vals;
    size_t val_bytes = len - off_vals;
    if ((val_bytes % 121) != 0) return false;
    size_t vcnt = val_bytes / 121;
    if (vcnt > 64) return false;
    out.validator_count = vcnt;
    if (vcnt == 0) {
        out.validators = nullptr;
    } else {
        out.validators = (Validator *)glorp_malloc(vcnt * sizeof(Validator));
        if (!out.validators) return false;
        for (size_t i = 0; i < vcnt; i++) {
            if (!decode_validator(val_buf + i * 121, out.validators[i])) return false;
        }
    }

    return true;
}
