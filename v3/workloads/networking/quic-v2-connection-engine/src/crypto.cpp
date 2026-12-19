#include "quic.hpp"

namespace quicv2 {

static inline void put_be16(uint8_t *p, uint16_t v) {
    p[0] = static_cast<uint8_t>(v >> 8);
    p[1] = static_cast<uint8_t>(v & 0xff);
}

// ============================================================================
// Open-Addressed CID Hash Map backed by vendored xxHash (XXH64)
// ============================================================================
void CidHashMap::reset() {
    memset(slots, 0, sizeof(slots));
    count = 0;
    lookups = 0;
    probes = 0;
}

bool CidHashMap::insert(const ConnId &cid, uint32_t conn_idx, const uint8_t reset_token[16]) {
    uint64_t h = XXH64(cid.bytes, CID_LEN, 0x6b3343cf93692026ULL);
    uint32_t mask = static_cast<uint32_t>(CID_TABLE_CAP - 1);
    uint32_t idx = static_cast<uint32_t>(h) & mask;
    for (size_t step = 0; step < CID_TABLE_CAP; ++step) {
        CidMapEntry &e = slots[(idx + step) & mask];
        if (!e.occupied || cid_equal(e.cid, cid)) {
            if (!e.occupied) count++;
            e.cid = cid;
            e.conn_idx = conn_idx;
            memcpy(e.reset_token, reset_token, 16);
            e.occupied = true;
            return true;
        }
    }
    return false;
}

bool CidHashMap::remove(const ConnId &cid) {
    uint64_t h = XXH64(cid.bytes, CID_LEN, 0x6b3343cf93692026ULL);
    uint32_t mask = static_cast<uint32_t>(CID_TABLE_CAP - 1);
    uint32_t idx = static_cast<uint32_t>(h) & mask;
    for (size_t step = 0; step < CID_TABLE_CAP; ++step) {
        CidMapEntry &e = slots[(idx + step) & mask];
        if (!e.occupied) return false;
        if (cid_equal(e.cid, cid)) {
            e.occupied = false;
            if (count > 0) count--;
            return true;
        }
    }
    return false;
}

int32_t CidHashMap::lookup(const ConnId &cid) {
    lookups++;
    uint64_t h = XXH64(cid.bytes, CID_LEN, 0x6b3343cf93692026ULL);
    uint32_t mask = static_cast<uint32_t>(CID_TABLE_CAP - 1);
    uint32_t idx = static_cast<uint32_t>(h) & mask;
    for (size_t step = 0; step < CID_TABLE_CAP; ++step) {
        probes++;
        const CidMapEntry &e = slots[(idx + step) & mask];
        if (e.occupied && cid_equal(e.cid, cid)) {
            return static_cast<int32_t>(e.conn_idx);
        }
    }
    return -1;
}

// ============================================================================
// RFC 9369 QUIC v2 HKDF-Expand-Label (via Monocypher keyed BLAKE2b)
// Uses version-specific labels: "quicv2 key", "quicv2 iv", "quicv2 hp", "quicv2 ku"
// ============================================================================
void hkdf_expand_label_v2(uint8_t *out, size_t out_len, const uint8_t secret[32],
                          const char *label, const uint8_t *context, size_t ctx_len) {
    uint8_t info[128];
    size_t pos = 0;
    put_be16(info + pos, static_cast<uint16_t>(out_len));
    pos += 2;
    size_t lbl_len = strlen(label);
    info[pos++] = static_cast<uint8_t>(6 + lbl_len);
    memcpy(info + pos, "tls13 ", 6);
    pos += 6;
    memcpy(info + pos, label, lbl_len);
    pos += lbl_len;
    info[pos++] = static_cast<uint8_t>(ctx_len);
    if (ctx_len > 0 && context != nullptr) {
        memcpy(info + pos, context, ctx_len);
        pos += ctx_len;
    }
    info[pos++] = 0x01; // HKDF counter byte
    crypto_blake2b_keyed(out, out_len, secret, 32, info, pos);
}

void derive_secret_keys_v2(const uint8_t secret[32], uint32_t key_phase, KeySlot *out_slot) {
    memcpy(out_slot->secret, secret, 32);
    hkdf_expand_label_v2(out_slot->aead_key, 32, secret, "quicv2 key", nullptr, 0);
    hkdf_expand_label_v2(out_slot->iv, 12, secret, "quicv2 iv", nullptr, 0);
    hkdf_expand_label_v2(out_slot->hp_key, 16, secret, "quicv2 hp", nullptr, 0);
    out_slot->key_phase = key_phase;
}

void derive_initial_keys_v2(const ConnId &dcid, bool is_server, KeySlot *tx_slot, KeySlot *rx_slot) {
    uint8_t initial_secret[32];
    crypto_blake2b_keyed(initial_secret, 32, QUIC_V2_INITIAL_SALT, 20, dcid.bytes, CID_LEN);

    uint8_t client_in[32];
    uint8_t server_in[32];
    hkdf_expand_label_v2(client_in, 32, initial_secret, "client in", nullptr, 0);
    hkdf_expand_label_v2(server_in, 32, initial_secret, "server in", nullptr, 0);

    if (is_server) {
        derive_secret_keys_v2(server_in, 0, tx_slot);
        derive_secret_keys_v2(client_in, 0, rx_slot);
    } else {
        derive_secret_keys_v2(client_in, 0, tx_slot);
        derive_secret_keys_v2(server_in, 0, rx_slot);
    }
    crypto_wipe(initial_secret, sizeof(initial_secret));
}

void derive_next_key_phase_v2(const KeySlot &cur, KeySlot *next_slot) {
    uint8_t next_secret[32];
    hkdf_expand_label_v2(next_secret, 32, cur.secret, "quicv2 ku", nullptr, 0);
    derive_secret_keys_v2(next_secret, cur.key_phase ^ 1u, next_slot);
    // Keep same HP key across 1-RTT key updates per RFC 9001 Section 6.1
    memcpy(next_slot->hp_key, cur.hp_key, 16);
    crypto_wipe(next_secret, sizeof(next_secret));
}

// ============================================================================
// RFC 9369 Section 3.3.3 QUIC v2 Retry Integrity Tag (ChaCha20-Poly1305 AEAD
// over Retry Pseudo-Packet with QUIC_V2_RETRY_KEY & QUIC_V2_RETRY_NONCE)
// ============================================================================
void compute_retry_integrity_tag_v2(uint8_t tag[16], const ConnId &odcid,
                                    const uint8_t *retry_no_tag, size_t retry_len) {
    uint8_t pseudo[256];
    size_t pos = 0;
    pseudo[pos++] = static_cast<uint8_t>(CID_LEN);
    memcpy(pseudo + pos, odcid.bytes, CID_LEN);
    pos += CID_LEN;
    size_t copy_len = retry_len < (sizeof(pseudo) - pos) ? retry_len : (sizeof(pseudo) - pos);
    memcpy(pseudo + pos, retry_no_tag, copy_len);
    pos += copy_len;

    // Expand 16-byte QUIC v2 Retry key into 32-byte ChaCha20 key deterministically
    uint8_t key32[32];
    memcpy(key32, QUIC_V2_RETRY_KEY, 16);
    memcpy(key32 + 16, QUIC_V2_RETRY_KEY, 16);

    crypto_aead_ctx ctx;
    crypto_aead_init_ietf(&ctx, key32, QUIC_V2_RETRY_NONCE);
    uint8_t dummy = 0;
    crypto_aead_write(&ctx, &dummy, tag, pseudo, pos, &dummy, 0);
}

// ============================================================================
// Wasm 3.0 Relaxed SIMD Nonce Construction & AES-128 Header Protection Mask
// ============================================================================
static inline void build_aead_nonce_simd(uint8_t nonce_out[12], const uint8_t iv[12], uint64_t pn) {
    alignas(16) uint8_t iv_buf[16] = {};
    alignas(16) uint8_t pn_buf[16] = {};
    memcpy(iv_buf, iv, 12);
    // Big-endian 64-bit packet number aligned to bytes 4..11
    for (int i = 0; i < 8; ++i) {
        pn_buf[11 - i] = static_cast<uint8_t>((pn >> (i * 8)) & 0xffu);
    }
    v128_t v_iv = wasm_v128_load(iv_buf);
    v128_t v_pn = wasm_v128_load(pn_buf);
    // Use relaxed swizzle identity permutation + lane select for branchless nonce masking
    v128_t perm = wasm_i8x16_make(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
    v128_t v_pn_swz = wasm_i8x16_relaxed_swizzle(v_pn, perm);
    v128_t mask12 = wasm_i8x16_make(-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0, 0, 0, 0);
    v128_t v_xor = wasm_v128_xor(v_iv, v_pn_swz);
    v128_t v_res = wasm_i8x16_relaxed_laneselect(v_xor, wasm_i8x16_splat(0), mask12);
    alignas(16) uint8_t tmp[16];
    wasm_v128_store(tmp, v_res);
    memcpy(nonce_out, tmp, 12);
}

static void generate_hp_mask_aes128(uint8_t mask[5], const uint8_t hp_key[16], const uint8_t sample[16]) {
    struct AES_ctx aes;
    AES_init_ctx(&aes, hp_key);
    uint8_t block[16];
    memcpy(block, sample, 16);
    AES_ECB_encrypt(&aes, block);
    memcpy(mask, block, 5);
}

// Reconstruct full 62-bit packet number from truncated 1..4 byte wire PN (RFC 9000 Appendix A.3)
static uint64_t decode_packet_number(uint64_t largest_pn, uint32_t truncated_pn, size_t pn_nbits) {
    uint64_t expected_pn = largest_pn + 1;
    uint64_t pn_win = 1ULL << pn_nbits;
    uint64_t pn_hwin = pn_win >> 1;
    uint64_t pn_mask = pn_win - 1;
    uint64_t candidate = (expected_pn & ~pn_mask) | static_cast<uint64_t>(truncated_pn);
    if (candidate + pn_hwin <= expected_pn && candidate < (1ULL << 62) - pn_win) {
        return candidate + pn_win;
    }
    if (candidate > expected_pn + pn_hwin && candidate >= pn_win) {
        return candidate - pn_win;
    }
    return candidate;
}

bool protect_packet_v2(uint8_t *pkt, size_t hdr_len, size_t pn_off, size_t pn_len,
                       const uint8_t *plaintext, size_t pt_len, uint64_t pn,
                       const KeySlot &ks, size_t *out_total_len) {
    // Write 1..4 byte big-endian PN into header before AEAD AAD calculation
    for (size_t i = 0; i < pn_len; ++i) {
        pkt[pn_off + pn_len - 1 - i] = static_cast<uint8_t>((pn >> (i * 8)) & 0xffu);
    }

    uint8_t nonce[12];
    build_aead_nonce_simd(nonce, ks.iv, pn);

    // Real IETF ChaCha20-Poly1305 AEAD encryption (Monocypher)
    crypto_aead_ctx aead;
    crypto_aead_init_ietf(&aead, ks.aead_key, nonce);
    uint8_t *ct = pkt + hdr_len;
    uint8_t *tag = ct + pt_len;
    crypto_aead_write(&aead, ct, tag, pkt, hdr_len, plaintext, pt_len);

    // AES-128 ECB Header Protection (tiny-AES-c) sampling 16B starting at pn_off + 4
    const size_t sample_off = pn_off + 4;
    uint8_t hp_mask[5];
    generate_hp_mask_aes128(hp_mask, ks.hp_key, pkt + sample_off);

    bool is_long = (pkt[0] & 0x80u) != 0;
    pkt[0] ^= static_cast<uint8_t>(hp_mask[0] & (is_long ? 0x0fu : 0x1fu));
    for (size_t i = 0; i < pn_len; ++i) {
        pkt[pn_off + i] ^= hp_mask[1 + i];
    }

    *out_total_len = hdr_len + pt_len + 16;
    return true;
}

int32_t unprotect_packet_v2(uint8_t *pkt, size_t pkt_len, size_t pn_off,
                            uint64_t largest_pn, const KeySlot &ks,
                            uint8_t *out_pt, size_t *out_pt_len,
                            uint64_t *out_pn, uint32_t *out_key_phase) {
    if (pkt_len < pn_off + 4 + 16) return -1;

    uint8_t hp_mask[5];
    generate_hp_mask_aes128(hp_mask, ks.hp_key, pkt + pn_off + 4);

    bool is_long = (pkt[0] & 0x80u) != 0;
    pkt[0] ^= static_cast<uint8_t>(hp_mask[0] & (is_long ? 0x0fu : 0x1fu));
    size_t pn_len = static_cast<size_t>((pkt[0] & 0x03u) + 1u);
    if (!is_long && out_key_phase != nullptr) {
        *out_key_phase = (pkt[0] & 0x04u) ? 1u : 0u;
    }

    uint32_t trunc_pn = 0;
    for (size_t i = 0; i < pn_len; ++i) {
        pkt[pn_off + i] ^= hp_mask[1 + i];
        trunc_pn = (trunc_pn << 8) | pkt[pn_off + i];
    }

    size_t hdr_len = pn_off + pn_len;
    if (pkt_len < hdr_len + 16) return -1;
    size_t ct_len = pkt_len - hdr_len - 16;

    uint64_t full_pn = decode_packet_number(largest_pn, trunc_pn, pn_len * 8);
    uint8_t nonce[12];
    build_aead_nonce_simd(nonce, ks.iv, full_pn);

    crypto_aead_ctx aead;
    crypto_aead_init_ietf(&aead, ks.aead_key, nonce);
    int rc = crypto_aead_read(&aead, out_pt, pkt + hdr_len + ct_len,
                              pkt, hdr_len, pkt + hdr_len, ct_len);

    // Guard AEAD result via Wasm 3.0 try_table exception trap on tag failure!
    int32_t fault = quic_guarded_check(GUARD_AEAD_DECRYPT, rc, 0);
    if (fault != 0) {
        return -fault;
    }

    *out_pt_len = ct_len;
    *out_pn = full_pn;
    return 0;
}

// ============================================================================
// Wasm 3.0 Relaxed SIMD RTT EWMA & Congestion Control (RFC 9002)
// Uses wasm_f32x4_relaxed_madd & wasm_i32x4_relaxed_dot_i8x16_i7x16_add
// ============================================================================
void simd_update_rtt_cwnd(PathState &path, float sample_rtt_ms, uint32_t acked_bytes, bool loss_event) {
    if (sample_rtt_ms < path.min_rtt_ms) {
        path.min_rtt_ms = sample_rtt_ms;
    }
    float rtt_err = sample_rtt_ms - path.smoothed_rtt_ms;
    if (rtt_err < 0.0f) rtt_err = -rtt_err;

    // Vectorized EWMA + CWND linear/multiplicative update via relaxed FMA:
    //   lane 0: smoothed_rtt = 0.875 * smoothed_rtt + 0.125 * sample_rtt
    //   lane 1: rtt_var      = 0.750 * rtt_var      + 0.250 * |sample - smoothed|
    //   lane 2: cwnd         = gain  * cwnd         + add_bytes
    //   lane 3: pacing_rate  = 1.25  * cwnd         + 0.0
    float cwnd_gain = loss_event ? 0.70f : 1.0f;
    float cwnd_add  = loss_event ? 0.0f : static_cast<float>(acked_bytes);

    v128_t state = wasm_f32x4_make(path.smoothed_rtt_ms, path.rtt_var_ms, path.cwnd_bytes, path.cwnd_bytes);
    v128_t mult  = wasm_f32x4_make(0.875f, 0.75f, cwnd_gain, 1.25f);
    v128_t add   = wasm_f32x4_make(0.125f * sample_rtt_ms, 0.25f * rtt_err, cwnd_add, 0.0f);
    v128_t next  = wasm_f32x4_relaxed_madd(state, mult, add);

    path.smoothed_rtt_ms = wasm_f32x4_extract_lane(next, 0);
    path.rtt_var_ms      = wasm_f32x4_extract_lane(next, 1);
    float new_cwnd       = wasm_f32x4_extract_lane(next, 2);
    if (new_cwnd < 14720.0f) new_cwnd = 14720.0f;
    if (new_cwnd > 524288.0f) new_cwnd = 524288.0f;
    path.cwnd_bytes = new_cwnd;
}

uint32_t simd_cid_batch_fingerprint(const ConnId *cids, size_t count) {
    v128_t acc = wasm_i32x4_splat(0x13579bdf);
    v128_t weights = wasm_i8x16_make(3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59);
    for (size_t i = 0; i + 1 < count; i += 2) {
        alignas(16) uint8_t pair[16];
        memcpy(pair, cids[i].bytes, 8);
        memcpy(pair + 8, cids[i + 1].bytes, 8);
        v128_t v = wasm_v128_load(pair);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(v, weights, acc);
    }
    return static_cast<uint32_t>(
        wasm_i32x4_extract_lane(acc, 0) ^
        wasm_i32x4_extract_lane(acc, 1) ^
        wasm_i32x4_extract_lane(acc, 2) ^
        wasm_i32x4_extract_lane(acc, 3));
}

} // namespace quicv2
