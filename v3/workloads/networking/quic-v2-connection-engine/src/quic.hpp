#pragma once

#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"

extern "C" {
#include "monocypher.h"
#include "aes.h"
#include "xxhash.h"

// Wasm 3.0 Multi-Memory & Exceptions imports resolved at merge time from quic_arenas.wat
void quic_arenas_reset(void);
void quic_pkt_arena_write(uint32_t arena_off, const void *src_m0, uint32_t len);
void quic_pkt_arena_read(void *dst_m0, uint32_t arena_off, uint32_t len);
void quic_crypto_arena_store(uint32_t arena_off, const void *src_m0, uint32_t len);
void quic_crypto_arena_load(void *dst_m0, uint32_t arena_off, uint32_t len);
void quic_crypto_arena_wipe(uint32_t arena_off, uint32_t len);
int32_t quic_guarded_check(int32_t kind, int32_t actual, int32_t expected);
uint64_t quic_arenas_digest(void);
}

namespace quicv2 {

// RFC 9369 QUIC Version 2 & RFC 9000 QUIC Version 1 constants
static constexpr uint32_t QUIC_VERSION_1 = 0x00000001u;
static constexpr uint32_t QUIC_VERSION_2 = 0x6b3343cfu;

// RFC 9369 Section 3.2 rotated long-header packet types (distinct from v1!)
enum class LongPktType : uint8_t {
    Retry     = 0x00, // v1 was 0x03
    Initial   = 0x01, // v1 was 0x00
    ZeroRtt   = 0x02, // v1 was 0x01
    Handshake = 0x03, // v1 was 0x02
};

enum class KeySpace : uint8_t {
    Initial     = 0,
    ZeroRtt     = 1,
    Handshake   = 2,
    Application = 3,
};

// RFC 9369 Section 3.3.1 QUIC v2 Initial Salt (20 bytes)
static constexpr uint8_t QUIC_V2_INITIAL_SALT[20] = {
    0x0d, 0xed, 0xe3, 0xde, 0xf7, 0x00, 0xa6, 0xdb, 0x81, 0x93,
    0x81, 0xbe, 0x6e, 0x26, 0x9d, 0xcb, 0xf9, 0xbd, 0x2e, 0xd9
};

// RFC 9369 Section 3.3.3 QUIC v2 Retry Integrity Tag Key (16B) & Nonce (12B)
static constexpr uint8_t QUIC_V2_RETRY_KEY[16] = {
    0x8f, 0xb4, 0xb0, 0x1b, 0x56, 0xac, 0x48, 0xe2,
    0x60, 0xfb, 0xcb, 0xce, 0xad, 0x7c, 0xcc, 0x92
};
static constexpr uint8_t QUIC_V2_RETRY_NONCE[12] = {
    0xd8, 0x69, 0x69, 0xbc, 0x2d, 0x7c, 0x6d, 0x99, 0x90, 0xef, 0xb0, 0x4a
};

// Exception guard kinds matching quic_arenas.wat
static constexpr int32_t GUARD_VERSION_MISMATCH = 1;
static constexpr int32_t GUARD_AEAD_DECRYPT     = 2;
static constexpr int32_t GUARD_RETRY_TAG        = 3;
static constexpr int32_t GUARD_PATH_CHALLENGE   = 4;
static constexpr int32_t GUARD_AMPLIFICATION    = 5;

static constexpr size_t CID_LEN = 8;
static constexpr size_t MAX_CONNS = 16;
static constexpr size_t CID_TABLE_CAP = 128; // power-of-2 open-addressed xxHash CID table
static constexpr size_t MAX_STREAMS_PER_CONN = 8;
static constexpr size_t MAX_PKT_BYTES = 1400;

struct ConnId {
    uint8_t bytes[CID_LEN];
};

inline bool cid_equal(const ConnId &a, const ConnId &b) {
    return memcmp(a.bytes, b.bytes, CID_LEN) == 0;
}

// 96-byte key schedule slot stored in isolated Memory 2 ($crypto_arena)
struct KeySlot {
    uint8_t secret[32];
    uint8_t aead_key[32];
    uint8_t iv[12];
    uint8_t hp_key[16];
    uint32_t key_phase;
};

struct Tuple4 {
    uint32_t src_ip;
    uint32_t dst_ip;
    uint16_t src_port;
    uint16_t dst_port;
};

struct PathState {
    Tuple4 addr;
    bool validated;
    bool challenge_pending;
    uint8_t challenge_data[8];
    uint32_t bytes_received;
    uint32_t bytes_sent;
    float smoothed_rtt_ms;
    float rtt_var_ms;
    float min_rtt_ms;
    float cwnd_bytes;
    uint32_t bytes_in_flight;
    uint32_t migrations_done;
};

struct StreamBuf {
    uint64_t stream_id;
    uint64_t rx_offset;
    uint64_t tx_offset;
    uint64_t max_data;
    uint64_t payload_digest;
    uint32_t total_rx_bytes;
    bool fin_received;
    bool active;
};

struct PnSpace {
    uint64_t next_pn;
    uint64_t largest_acked;
    uint64_t largest_recv_pn;
    uint32_t ack_eliciting_rx;
    uint32_t packets_sent;
    uint32_t packets_recv;
    uint32_t lost_packets;
};

struct QuicConn {
    uint32_t conn_idx;
    bool is_server;
    bool handshake_done;
    bool zero_rtt_accepted;
    bool retry_verified;
    bool closed;
    uint32_t version;
    ConnId local_cid;
    ConnId peer_cid;
    ConnId backup_cids[4];
    uint8_t stateless_reset_tokens[4][16];
    uint32_t active_cid_seq;
    uint32_t retired_cid_count;
    uint8_t x25519_sk[32];
    uint8_t x25519_pk[32];
    uint8_t shared_secret[32];
    uint8_t transcript_hash[32];
    uint8_t retry_token[24];
    uint32_t key_phase;
    uint32_t key_updates;
    uint32_t crypto_arena_base; // offset into Memory 2 ($crypto_arena)
    PnSpace spaces[4];          // Initial, ZeroRtt, Handshake, Application
    PathState active_path;
    PathState migrating_path;
    StreamBuf streams[MAX_STREAMS_PER_CONN];
    uint64_t conn_max_data;
    uint64_t conn_data_rx;
    uint32_t frames_decoded;
    uint32_t coalesced_dgrams_rx;
    uint64_t close_error_code;
    uint64_t state_digest;
};

struct CidMapEntry {
    ConnId cid;
    uint32_t conn_idx;
    uint8_t reset_token[16];
    bool occupied;
};

struct CidHashMap {
    CidMapEntry slots[CID_TABLE_CAP];
    uint32_t count;
    uint32_t lookups;
    uint32_t probes;

    void reset();
    bool insert(const ConnId &cid, uint32_t conn_idx, const uint8_t reset_token[16]);
    bool remove(const ConnId &cid);
    int32_t lookup(const ConnId &cid);
};

// Packet ring slot metadata pointing into Memory 1 ($pkt_arena)
struct PktRingSlot {
    uint32_t arena_off;
    uint32_t len;
    Tuple4 addr;
};

struct EngineStats {
    uint32_t packets_protected;
    uint32_t packets_unprotected;
    uint32_t coalesced_datagrams;
    uint32_t retry_packets_verified;
    uint32_t zero_rtt_packets_ok;
    uint32_t path_migrations_ok;
    uint32_t key_updates_ok;
    uint32_t faults_caught_exn;
    uint32_t version_upgrades;
};

// Varint helpers (RFC 9000 Section 16)
size_t varint_encode(uint8_t *dst, uint64_t val);
size_t varint_decode(const uint8_t *src, size_t avail, uint64_t *out);

// Crypto & Relaxed SIMD primitives (src/crypto.cpp)
void derive_initial_keys_v2(const ConnId &dcid, bool is_server, KeySlot *tx_slot, KeySlot *rx_slot);
void derive_secret_keys_v2(const uint8_t secret[32], uint32_t key_phase, KeySlot *out_slot);
void derive_next_key_phase_v2(const KeySlot &cur, KeySlot *next_slot);
void hkdf_expand_label_v2(uint8_t *out, size_t out_len, const uint8_t secret[32],
                          const char *label, const uint8_t *context, size_t ctx_len);
void compute_retry_integrity_tag_v2(uint8_t tag[16], const ConnId &odcid,
                                    const uint8_t *retry_no_tag, size_t retry_len);
bool protect_packet_v2(uint8_t *pkt, size_t hdr_len, size_t pn_off, size_t pn_len,
                       const uint8_t *plaintext, size_t pt_len, uint64_t pn,
                       const KeySlot &ks, size_t *out_total_len);
int32_t unprotect_packet_v2(uint8_t *pkt, size_t pkt_len, size_t pn_off,
                            uint64_t largest_pn, const KeySlot &ks,
                            uint8_t *out_pt, size_t *out_pt_len,
                            uint64_t *out_pn, uint32_t *out_key_phase);
void simd_update_rtt_cwnd(PathState &path, float sample_rtt_ms, uint32_t acked_bytes, bool loss_event);
uint32_t simd_cid_batch_fingerprint(const ConnId *cids, size_t count);

// Tail-call frame decoder & builders (src/frames.cpp)
int32_t decode_frames_tailcall(QuicConn &conn, KeySpace space,
                               const uint8_t *buf, size_t len, uint32_t *out_frames);
size_t build_crypto_frame(uint8_t *dst, uint64_t off, const uint8_t *data, size_t len);
size_t build_stream_frame(uint8_t *dst, uint64_t sid, uint64_t off, const uint8_t *data, size_t len, bool fin);
size_t build_ack_frame(uint8_t *dst, uint64_t largest_acked, uint64_t ack_delay, uint64_t first_range);
size_t build_new_cid_frame(uint8_t *dst, uint64_t seq, uint64_t retire_prior,
                           const ConnId &cid, const uint8_t token[16]);
size_t build_retire_cid_frame(uint8_t *dst, uint64_t seq);
size_t build_path_challenge_frame(uint8_t *dst, const uint8_t data[8]);
size_t build_path_response_frame(uint8_t *dst, const uint8_t data[8]);
size_t build_handshake_done_frame(uint8_t *dst);
size_t build_conn_close_frame(uint8_t *dst, uint64_t err_code);

// Transport engine (src/engine.cpp)
class QuicV2Engine {
public:
    QuicConn clients[MAX_CONNS];
    QuicConn servers[MAX_CONNS];
    CidHashMap server_cid_map;
    CidHashMap client_cid_map;
    EngineStats stats;
    uint32_t pkt_ring_cursor;

    void reset();
    void init_pair(uint32_t idx, uint64_t seed);
    uint32_t arena_push_dgram(const uint8_t *dgram, size_t len);
    void store_key_slot(const QuicConn &conn, KeySpace ks, bool is_tx, const KeySlot &slot);
    void load_key_slot(const QuicConn &conn, KeySpace ks, bool is_tx, KeySlot *slot);

    size_t emit_long_packet(QuicConn &sender, LongPktType ltype, KeySpace ks,
                            const uint8_t *token, size_t token_len,
                            const uint8_t *frames, size_t frames_len,
                            uint8_t *out_buf);
    size_t emit_short_packet(QuicConn &sender, const uint8_t *frames, size_t frames_len,
                             uint8_t *out_buf);
    size_t emit_retry_packet(const QuicConn &server, const ConnId &odcid,
                             const ConnId &client_scid, uint8_t *out_buf);

    int32_t receive_datagram(QuicConn *pool, CidHashMap &cid_map,
                             const Tuple4 &src_tuple, uint32_t arena_off, uint32_t dgram_len);
    int32_t receive_retry(QuicConn &client, const ConnId &odcid,
                          const uint8_t *pkt, size_t pkt_len);
    void perform_key_update(QuicConn &conn);
    void run_full_session(uint32_t idx, uint64_t seed);
    uint64_t compute_digest() const;
};

} // namespace quicv2
