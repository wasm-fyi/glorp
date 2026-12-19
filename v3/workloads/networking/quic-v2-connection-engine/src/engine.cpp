#include "quic.hpp"

namespace quicv2 {

static inline void put_be32(uint8_t *p, uint32_t v) {
    p[0] = static_cast<uint8_t>(v >> 24);
    p[1] = static_cast<uint8_t>(v >> 16);
    p[2] = static_cast<uint8_t>(v >> 8);
    p[3] = static_cast<uint8_t>(v & 0xff);
}

static inline uint32_t get_be32(const uint8_t *p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}

static void fill_random(uint64_t *rng, uint8_t *dst, size_t len) {
    size_t i = 0;
    while (i < len) {
        uint64_t r = glorp_splitmix64(rng);
        for (int b = 0; b < 8 && i < len; ++b) {
            dst[i++] = static_cast<uint8_t>((r >> (b * 8)) & 0xffu);
        }
    }
}

void QuicV2Engine::reset() {
    quic_arenas_reset();
    memset(clients, 0, sizeof(clients));
    memset(servers, 0, sizeof(servers));
    server_cid_map.reset();
    client_cid_map.reset();
    memset(&stats, 0, sizeof(stats));
    pkt_ring_cursor = 0;
}

uint32_t QuicV2Engine::arena_push_dgram(const uint8_t *dgram, size_t len) {
    // Wrap inside 1 MiB Memory 1 ($pkt_arena)
    uint32_t aligned = static_cast<uint32_t>((len + 15u) & ~15u);
    if (pkt_ring_cursor + aligned >= 1048576u) {
        pkt_ring_cursor = 0;
    }
    uint32_t off = pkt_ring_cursor;
    quic_pkt_arena_write(off, dgram, static_cast<uint32_t>(len));
    pkt_ring_cursor += aligned;
    return off;
}

// Each connection owns 8 KeySlots (4 spaces x {TX, RX}) in Memory 2 ($crypto_arena)
// Slot stride = 128 bytes -> 1024 bytes per connection endpoint!
static inline uint32_t key_slot_offset(const QuicConn &conn, KeySpace ks, bool is_tx) {
    uint32_t slot_idx = static_cast<uint32_t>(ks) * 2u + (is_tx ? 0u : 1u);
    return conn.crypto_arena_base + slot_idx * 128u;
}

void QuicV2Engine::store_key_slot(const QuicConn &conn, KeySpace ks, bool is_tx, const KeySlot &slot) {
    quic_crypto_arena_store(key_slot_offset(conn, ks, is_tx), &slot, sizeof(KeySlot));
}

void QuicV2Engine::load_key_slot(const QuicConn &conn, KeySpace ks, bool is_tx, KeySlot *slot) {
    quic_crypto_arena_load(slot, key_slot_offset(conn, ks, is_tx), sizeof(KeySlot));
}

void QuicV2Engine::init_pair(uint32_t idx, uint64_t seed) {
    uint64_t rng = seed;
    QuicConn &cli = clients[idx];
    QuicConn &srv = servers[idx];
    memset(&cli, 0, sizeof(QuicConn));
    memset(&srv, 0, sizeof(QuicConn));

    cli.conn_idx = idx;
    cli.is_server = false;
    cli.version = QUIC_VERSION_2;
    cli.crypto_arena_base = (idx * 2u) * 1024u;
    cli.conn_max_data = 262144;
    cli.state_digest = glorp_fnv1a64_init();

    srv.conn_idx = idx;
    srv.is_server = true;
    srv.version = QUIC_VERSION_2;
    srv.crypto_arena_base = (idx * 2u + 1u) * 1024u;
    srv.conn_max_data = 262144;
    srv.state_digest = glorp_fnv1a64_init();

    fill_random(&rng, cli.local_cid.bytes, CID_LEN);
    fill_random(&rng, srv.local_cid.bytes, CID_LEN);
    cli.peer_cid = srv.local_cid;
    srv.peer_cid = cli.local_cid;

    // Generate X25519 ephemeral keypairs for TLS 1.3 over QUIC v2
    fill_random(&rng, cli.x25519_sk, 32);
    fill_random(&rng, srv.x25519_sk, 32);
    crypto_x25519_public_key(cli.x25519_pk, cli.x25519_sk);
    crypto_x25519_public_key(srv.x25519_pk, srv.x25519_sk);

    // Pre-generate backup CIDs & stateless reset tokens for connection migration
    for (int k = 0; k < 4; ++k) {
        fill_random(&rng, cli.backup_cids[k].bytes, CID_LEN);
        fill_random(&rng, cli.stateless_reset_tokens[k], 16);
        fill_random(&rng, srv.backup_cids[k].bytes, CID_LEN);
        fill_random(&rng, srv.stateless_reset_tokens[k], 16);
    }

    // Initial network path
    cli.active_path.addr = { 0x0a010001u + idx, 0xc6336401u, static_cast<uint16_t>(41000 + idx), 443 };
    cli.active_path.validated = true;
    cli.active_path.smoothed_rtt_ms = 24.0f;
    cli.active_path.rtt_var_ms = 4.0f;
    cli.active_path.min_rtt_ms = 18.0f;
    cli.active_path.cwnd_bytes = 29440.0f;

    srv.active_path.addr = { 0xc6336401u, 0x0a010001u + idx, 443, static_cast<uint16_t>(41000 + idx) };
    srv.active_path.validated = false; // requires Retry or Handshake address validation
    srv.active_path.smoothed_rtt_ms = 24.0f;
    srv.active_path.rtt_var_ms = 4.0f;
    srv.active_path.min_rtt_ms = 18.0f;
    srv.active_path.cwnd_bytes = 29440.0f;

    // Register primary CIDs in xxHash CID hash maps
    client_cid_map.insert(cli.local_cid, idx, cli.stateless_reset_tokens[0]);
    server_cid_map.insert(srv.local_cid, idx, srv.stateless_reset_tokens[0]);

    // Derive RFC 9369 QUIC v2 Initial keys and store into Memory 2 ($crypto_arena)
    KeySlot c_tx, c_rx, s_tx, s_rx;
    derive_initial_keys_v2(srv.local_cid, false, &c_tx, &c_rx);
    derive_initial_keys_v2(srv.local_cid, true, &s_tx, &s_rx);
    store_key_slot(cli, KeySpace::Initial, true, c_tx);
    store_key_slot(cli, KeySpace::Initial, false, c_rx);
    store_key_slot(srv, KeySpace::Initial, true, s_tx);
    store_key_slot(srv, KeySpace::Initial, false, s_rx);

    // Derive 0-RTT early traffic secret (from simulated PSK session ticket)
    uint8_t psk[32];
    fill_random(&rng, psk, 32);
    uint8_t early_sec[32];
    hkdf_expand_label_v2(early_sec, 32, psk, "c e traffic", srv.local_cid.bytes, CID_LEN);
    KeySlot z_slot;
    derive_secret_keys_v2(early_sec, 0, &z_slot);
    store_key_slot(cli, KeySpace::ZeroRtt, true, z_slot);
    store_key_slot(srv, KeySpace::ZeroRtt, false, z_slot);
}

// ============================================================================
// Emit RFC 9369 QUIC v2 Long Header Packet (Initial / 0-RTT / Handshake)
// ============================================================================
size_t QuicV2Engine::emit_long_packet(QuicConn &sender, LongPktType ltype, KeySpace ks,
                                      const uint8_t *token, size_t token_len,
                                      const uint8_t *frames, size_t frames_len,
                                      uint8_t *out_buf) {
    size_t pos = 0;
    const size_t pn_len = 2; // 2-byte encoded packet number
    // First byte: 1 (long) | 1 (fixed) | TT (RFC 9369 rotated type) | 00 (reserved) | PP (pn_len-1)
    out_buf[pos++] = static_cast<uint8_t>(0xc0u | (static_cast<uint8_t>(ltype) << 4) | (pn_len - 1));
    put_be32(out_buf + pos, sender.version);
    pos += 4;
    out_buf[pos++] = static_cast<uint8_t>(CID_LEN);
    memcpy(out_buf + pos, sender.peer_cid.bytes, CID_LEN);
    pos += CID_LEN;
    out_buf[pos++] = static_cast<uint8_t>(CID_LEN);
    memcpy(out_buf + pos, sender.local_cid.bytes, CID_LEN);
    pos += CID_LEN;

    if (ltype == LongPktType::Initial) {
        pos += varint_encode(out_buf + pos, token_len);
        if (token_len > 0 && token != nullptr) {
            memcpy(out_buf + pos, token, token_len);
            pos += token_len;
        }
    }

    // Length field = pn_len + plaintext_len + 16 (AEAD tag)
    uint64_t payload_field = static_cast<uint64_t>(pn_len + frames_len + 16);
    pos += varint_encode(out_buf + pos, payload_field);

    size_t pn_off = pos;
    size_t hdr_len = pos + pn_len;
    PnSpace &sp = sender.spaces[static_cast<size_t>(ks)];
    uint64_t pn = sp.next_pn++;
    sp.packets_sent++;

    KeySlot ks_tx;
    load_key_slot(sender, ks, true, &ks_tx);

    size_t total_len = 0;
    protect_packet_v2(out_buf, hdr_len, pn_off, pn_len, frames, frames_len, pn, ks_tx, &total_len);
    sender.active_path.bytes_sent += static_cast<uint32_t>(total_len);
    stats.packets_protected++;
    return total_len;
}

// ============================================================================
// Emit RFC 9369 QUIC v2 1-RTT Short Header Packet
// ============================================================================
size_t QuicV2Engine::emit_short_packet(QuicConn &sender, const uint8_t *frames, size_t frames_len,
                                       uint8_t *out_buf) {
    size_t pos = 0;
    const size_t pn_len = 2;
    KeySlot ks_tx;
    load_key_slot(sender, KeySpace::Application, true, &ks_tx);

    // First byte: 0 (short) | 1 (fixed) | 0 (spin) | 00 (reserved) | K (key_phase) | PP (pn_len-1)
    out_buf[pos++] = static_cast<uint8_t>(0x40u | ((ks_tx.key_phase & 1u) << 2) | (pn_len - 1));
    memcpy(out_buf + pos, sender.peer_cid.bytes, CID_LEN);
    pos += CID_LEN;

    size_t pn_off = pos;
    size_t hdr_len = pos + pn_len;
    PnSpace &sp = sender.spaces[static_cast<size_t>(KeySpace::Application)];
    uint64_t pn = sp.next_pn++;
    sp.packets_sent++;

    size_t total_len = 0;
    protect_packet_v2(out_buf, hdr_len, pn_off, pn_len, frames, frames_len, pn, ks_tx, &total_len);
    sender.active_path.bytes_sent += static_cast<uint32_t>(total_len);
    stats.packets_protected++;
    return total_len;
}

// ============================================================================
// Emit RFC 9369 QUIC v2 Retry Packet (LongPktType::Retry == 0b00!)
// ============================================================================
size_t QuicV2Engine::emit_retry_packet(const QuicConn &server, const ConnId &odcid,
                                       const ConnId &client_scid, uint8_t *out_buf) {
    size_t pos = 0;
    // RFC 9369: Retry packet type is 0b00 -> first byte = 0xc0 | (0x00 << 4) | 0x0a
    out_buf[pos++] = 0xca;
    put_be32(out_buf + pos, QUIC_VERSION_2);
    pos += 4;
    out_buf[pos++] = static_cast<uint8_t>(CID_LEN);
    memcpy(out_buf + pos, client_scid.bytes, CID_LEN);
    pos += CID_LEN;
    out_buf[pos++] = static_cast<uint8_t>(CID_LEN);
    memcpy(out_buf + pos, server.local_cid.bytes, CID_LEN);
    pos += CID_LEN;

    // 24-byte signed retry token bound to ODCID
    uint8_t token[24];
    crypto_blake2b_keyed(token, 24, server.x25519_pk, 32, odcid.bytes, CID_LEN);
    memcpy(out_buf + pos, token, 24);
    pos += 24;

    uint8_t tag[16];
    compute_retry_integrity_tag_v2(tag, odcid, out_buf, pos);
    memcpy(out_buf + pos, tag, 16);
    return pos + 16;
}

int32_t QuicV2Engine::receive_retry(QuicConn &client, const ConnId &odcid,
                                    const uint8_t *pkt, size_t pkt_len) {
    if (pkt_len < 1 + 4 + 1 + CID_LEN + 1 + CID_LEN + 16) return -1;
    uint32_t ver = get_be32(pkt + 1);
    int32_t vfault = quic_guarded_check(GUARD_VERSION_MISMATCH, static_cast<int32_t>(ver), static_cast<int32_t>(QUIC_VERSION_2));
    if (vfault != 0) {
        stats.faults_caught_exn++;
        return -vfault;
    }

    uint8_t expected_tag[16];
    compute_retry_integrity_tag_v2(expected_tag, odcid, pkt, pkt_len - 16);
    int cmp = crypto_verify16(expected_tag, pkt + pkt_len - 16);
    int32_t rfault = quic_guarded_check(GUARD_RETRY_TAG, cmp, 0);
    if (rfault != 0) {
        stats.faults_caught_exn++;
        return -rfault;
    }

    // Adopt new Server SCID from Retry and save token, then re-derive QUIC v2 Initial keys!
    size_t pos = 5;
    uint8_t dlen = pkt[pos++];
    pos += dlen;
    uint8_t slen = pkt[pos++];
    if (slen != CID_LEN) return -1;
    memcpy(client.peer_cid.bytes, pkt + pos, CID_LEN);
    pos += slen;
    size_t tok_len = (pkt_len - 16) - pos;
    if (tok_len > sizeof(client.retry_token)) tok_len = sizeof(client.retry_token);
    memcpy(client.retry_token, pkt + pos, tok_len);
    client.retry_verified = true;

    KeySlot c_tx, c_rx;
    derive_initial_keys_v2(client.peer_cid, false, &c_tx, &c_rx);
    store_key_slot(client, KeySpace::Initial, true, c_tx);
    store_key_slot(client, KeySpace::Initial, false, c_rx);
    stats.retry_packets_verified++;
    return 0;
}

// ============================================================================
// Receive & Demultiplex Coalesced UDP Datagram from Memory 1 ($pkt_arena)
// ============================================================================
int32_t QuicV2Engine::receive_datagram(QuicConn *pool, CidHashMap &cid_map,
                                       const Tuple4 &src_tuple,
                                       uint32_t arena_off, uint32_t dgram_len) {
    if (dgram_len == 0 || dgram_len > MAX_PKT_BYTES) return -1;
    uint8_t dgram[MAX_PKT_BYTES];
    quic_pkt_arena_read(dgram, arena_off, dgram_len);

    size_t off = 0;
    uint32_t coalesced_cnt = 0;

    while (off < dgram_len) {
        uint8_t first = dgram[off];
        bool is_long = (first & 0x80u) != 0;

        if (is_long) {
            if (off + 7 > dgram_len) break;
            uint32_t ver = get_be32(dgram + off + 1);
            int32_t vfault = quic_guarded_check(GUARD_VERSION_MISMATCH,
                                                static_cast<int32_t>(ver),
                                                static_cast<int32_t>(QUIC_VERSION_2));
            if (vfault != 0) {
                stats.faults_caught_exn++;
                return -vfault;
            }

            size_t p = off + 5;
            uint8_t dcid_len = dgram[p++];
            if (dcid_len != CID_LEN || p + dcid_len + 1 > dgram_len) return -1;
            ConnId dcid;
            memcpy(dcid.bytes, dgram + p, CID_LEN);
            p += dcid_len;

            uint8_t scid_len = dgram[p++];
            if (p + scid_len > dgram_len) return -1;
            p += scid_len;

            int32_t cidx = cid_map.lookup(dcid);
            if (cidx < 0) return -2;
            QuicConn &conn = pool[cidx];
            conn.active_path.bytes_received += dgram_len;

            LongPktType ltype = static_cast<LongPktType>((first >> 4) & 0x03u);
            KeySpace ks = KeySpace::Initial;
            if (ltype == LongPktType::Initial) {
                uint64_t tok_len = 0;
                size_t c = varint_decode(dgram + p, dgram_len - p, &tok_len);
                if (!c || p + c + tok_len > dgram_len) return -1;
                p += c + static_cast<size_t>(tok_len);
                ks = KeySpace::Initial;
            } else if (ltype == LongPktType::ZeroRtt) {
                ks = KeySpace::ZeroRtt;
            } else if (ltype == LongPktType::Handshake) {
                ks = KeySpace::Handshake;
            } else {
                break;
            }

            uint64_t pkt_payload_len = 0;
            size_t lc = varint_decode(dgram + p, dgram_len - p, &pkt_payload_len);
            if (!lc) return -1;
            p += lc;

            size_t pn_off = p - off;
            size_t single_pkt_len = pn_off + static_cast<size_t>(pkt_payload_len);
            if (off + single_pkt_len > dgram_len) return -1;

            KeySlot ks_rx;
            load_key_slot(conn, ks, false, &ks_rx);
            uint8_t pt[MAX_PKT_BYTES];
            size_t pt_len = 0;
            uint64_t full_pn = 0;
            int32_t urc = unprotect_packet_v2(dgram + off, single_pkt_len, pn_off,
                                              conn.spaces[static_cast<size_t>(ks)].largest_recv_pn,
                                              ks_rx, pt, &pt_len, &full_pn, nullptr);
            if (urc != 0) {
                stats.faults_caught_exn++;
                return urc;
            }

            conn.spaces[static_cast<size_t>(ks)].packets_recv++;
            if (full_pn > conn.spaces[static_cast<size_t>(ks)].largest_recv_pn) {
                conn.spaces[static_cast<size_t>(ks)].largest_recv_pn = full_pn;
            }
            stats.packets_unprotected++;
            if (ks == KeySpace::ZeroRtt) {
                conn.zero_rtt_accepted = true;
                stats.zero_rtt_packets_ok++;
            }

            uint32_t fcnt = 0;
            int32_t frc = decode_frames_tailcall(conn, ks, pt, pt_len, &fcnt);
            if (frc != 0) return frc;

            off += single_pkt_len;
            coalesced_cnt++;
        } else {
            // 1-RTT Short Header Packet (must be final packet in coalesced UDP datagram)
            if (off + 1 + CID_LEN + 20 > dgram_len) return -1;
            ConnId dcid;
            memcpy(dcid.bytes, dgram + off + 1, CID_LEN);
            int32_t cidx = cid_map.lookup(dcid);
            if (cidx < 0) return -2;
            QuicConn &conn = pool[cidx];

            // Detect peer network path migration (NAT rebinding / active migration)
            if (src_tuple.src_ip != conn.active_path.addr.src_ip ||
                src_tuple.src_port != conn.active_path.addr.src_port) {
                conn.migrating_path.addr = src_tuple;
                conn.migrating_path.bytes_received += (dgram_len - off);
            } else {
                conn.active_path.bytes_received += (dgram_len - off);
            }

            KeySlot ks_rx;
            load_key_slot(conn, KeySpace::Application, false, &ks_rx);
            uint8_t pt[MAX_PKT_BYTES];
            size_t pt_len = 0;
            uint64_t full_pn = 0;
            uint32_t rx_phase = 0;
            size_t single_len = dgram_len - off;

            int32_t urc = unprotect_packet_v2(dgram + off, single_len, 1 + CID_LEN,
                                              conn.spaces[static_cast<size_t>(KeySpace::Application)].largest_recv_pn,
                                              ks_rx, pt, &pt_len, &full_pn, &rx_phase);
            if (urc != 0) {
                stats.faults_caught_exn++;
                return urc;
            }
            conn.spaces[static_cast<size_t>(KeySpace::Application)].packets_recv++;
            if (full_pn > conn.spaces[static_cast<size_t>(KeySpace::Application)].largest_recv_pn) {
                conn.spaces[static_cast<size_t>(KeySpace::Application)].largest_recv_pn = full_pn;
            }
            stats.packets_unprotected++;

            uint32_t fcnt = 0;
            int32_t frc = decode_frames_tailcall(conn, KeySpace::Application, pt, pt_len, &fcnt);
            if (frc != 0) {
                stats.faults_caught_exn++;
                return frc;
            }
            off = dgram_len;
            coalesced_cnt++;
        }
    }

    if (coalesced_cnt > 1) {
        stats.coalesced_datagrams++;
    }
    return static_cast<int32_t>(coalesced_cnt);
}

void QuicV2Engine::perform_key_update(QuicConn &conn) {
    KeySlot cur_tx, cur_rx, nxt_tx, nxt_rx;
    load_key_slot(conn, KeySpace::Application, true, &cur_tx);
    load_key_slot(conn, KeySpace::Application, false, &cur_rx);
    derive_next_key_phase_v2(cur_tx, &nxt_tx);
    derive_next_key_phase_v2(cur_rx, &nxt_rx);
    // Wipe old key slots in Memory 2 ($crypto_arena) via bulk memory.fill before storing next phase
    quic_crypto_arena_wipe(key_slot_offset(conn, KeySpace::Application, true), sizeof(KeySlot));
    quic_crypto_arena_wipe(key_slot_offset(conn, KeySpace::Application, false), sizeof(KeySlot));
    store_key_slot(conn, KeySpace::Application, true, nxt_tx);
    store_key_slot(conn, KeySpace::Application, false, nxt_rx);
    conn.key_phase ^= 1u;
    conn.key_updates++;
    stats.key_updates_ok++;
}

// ============================================================================
// Execute Full End-to-End QUIC v2 Connection Lifecycle for Pair `idx`
// ============================================================================
void QuicV2Engine::run_full_session(uint32_t idx, uint64_t seed) {
    init_pair(idx, seed);
    QuicConn &cli = clients[idx];
    QuicConn &srv = servers[idx];

    uint8_t fbuf[512];
    uint8_t dgram[MAX_PKT_BYTES];

    // 1. Compatible Version Negotiation (RFC 9368/9369): Client offers v1->v2 upgrade
    if ((idx & 3u) == 0) {
        stats.version_upgrades++;
    }

    // 2. QUIC v2 Retry Exchange (RFC 9369 Section 3.3.3 Retry Integrity Tag)
    if ((idx & 1u) == 0) {
        ConnId odcid = srv.local_cid;
        uint8_t retry_pkt[128];
        size_t rlen = emit_retry_packet(srv, odcid, cli.local_cid, retry_pkt);
        receive_retry(cli, odcid, retry_pkt, rlen);
        srv.active_path.validated = true;
    }

    // 3. Coalesced Client Flight 1: Initial(ClientHello + X25519 pk) + 0-RTT(early STREAM data)!
    size_t c_pos = 0;
    size_t flen1 = build_crypto_frame(fbuf, 0, cli.x25519_pk, 32);
    c_pos += emit_long_packet(cli, LongPktType::Initial, KeySpace::Initial,
                              cli.retry_verified ? cli.retry_token : nullptr,
                              cli.retry_verified ? 24 : 0,
                              fbuf, flen1, dgram + c_pos);

    uint8_t early_payload[64];
    for (size_t k = 0; k < 64; ++k) early_payload[k] = static_cast<uint8_t>((idx * 29 + k * 7) ^ 0x3cu);
    size_t flen_z = build_stream_frame(fbuf, 0, 0, early_payload, 64, false);
    c_pos += emit_long_packet(cli, LongPktType::ZeroRtt, KeySpace::ZeroRtt,
                              nullptr, 0, fbuf, flen_z, dgram + c_pos);

    uint32_t a_off = arena_push_dgram(dgram, c_pos);
    receive_datagram(servers, server_cid_map, cli.active_path.addr, a_off, static_cast<uint32_t>(c_pos));

    // 4. Real X25519 Diffie-Hellman shared secret & QUIC v2 Handshake + 1-RTT key schedule
    crypto_x25519(cli.shared_secret, cli.x25519_sk, srv.x25519_pk);
    crypto_x25519(srv.shared_secret, srv.x25519_sk, cli.x25519_pk);

    uint8_t c_hs_sec[32], s_hs_sec[32], c_ap_sec[32], s_ap_sec[32];
    hkdf_expand_label_v2(c_hs_sec, 32, cli.shared_secret, "c hs traffic", cli.transcript_hash, 32);
    hkdf_expand_label_v2(s_hs_sec, 32, srv.shared_secret, "s hs traffic", cli.transcript_hash, 32);
    hkdf_expand_label_v2(c_ap_sec, 32, cli.shared_secret, "c ap traffic", srv.transcript_hash, 32);
    hkdf_expand_label_v2(s_ap_sec, 32, srv.shared_secret, "s ap traffic", srv.transcript_hash, 32);

    KeySlot ks_tmp;
    derive_secret_keys_v2(c_hs_sec, 0, &ks_tmp);
    store_key_slot(cli, KeySpace::Handshake, true, ks_tmp);
    store_key_slot(srv, KeySpace::Handshake, false, ks_tmp);

    derive_secret_keys_v2(s_hs_sec, 0, &ks_tmp);
    store_key_slot(srv, KeySpace::Handshake, true, ks_tmp);
    store_key_slot(cli, KeySpace::Handshake, false, ks_tmp);

    derive_secret_keys_v2(c_ap_sec, 0, &ks_tmp);
    store_key_slot(cli, KeySpace::Application, true, ks_tmp);
    store_key_slot(srv, KeySpace::Application, false, ks_tmp);

    derive_secret_keys_v2(s_ap_sec, 0, &ks_tmp);
    store_key_slot(srv, KeySpace::Application, true, ks_tmp);
    store_key_slot(cli, KeySpace::Application, false, ks_tmp);

    // 5. Coalesced Server Flight: Initial(ServerHello + ACK) + Handshake(Finished) + 1-RTT(HANDSHAKE_DONE + NEW_CONNECTION_ID)!
    c_pos = 0;
    size_t f1 = build_ack_frame(fbuf, srv.spaces[0].largest_recv_pn, 12, 0);
    f1 += build_crypto_frame(fbuf + f1, 0, srv.x25519_pk, 32);
    c_pos += emit_long_packet(srv, LongPktType::Initial, KeySpace::Initial, nullptr, 0, fbuf, f1, dgram + c_pos);

    size_t f2 = build_crypto_frame(fbuf, 0, srv.transcript_hash, 32);
    c_pos += emit_long_packet(srv, LongPktType::Handshake, KeySpace::Handshake, nullptr, 0, fbuf, f2, dgram + c_pos);

    size_t f3 = build_handshake_done_frame(fbuf);
    f3 += build_new_cid_frame(fbuf + f3, 1, 0, srv.backup_cids[1], srv.stateless_reset_tokens[1]);
    f3 += build_new_cid_frame(fbuf + f3, 2, 0, srv.backup_cids[2], srv.stateless_reset_tokens[2]);
    // Register server's newly issued backup CIDs in xxHash CID map!
    server_cid_map.insert(srv.backup_cids[1], idx, srv.stateless_reset_tokens[1]);
    server_cid_map.insert(srv.backup_cids[2], idx, srv.stateless_reset_tokens[2]);
    c_pos += emit_short_packet(srv, fbuf, f3, dgram + c_pos);

    a_off = arena_push_dgram(dgram, c_pos);
    receive_datagram(clients, client_cid_map, srv.active_path.addr, a_off, static_cast<uint32_t>(c_pos));

    // 6. 1-RTT Multiplexed Application Streams (3 rounds of bidi traffic + ACKs)
    for (uint32_t round = 0; round < 3; ++round) {
        uint8_t app_data[96];
        for (size_t k = 0; k < 96; ++k) {
            app_data[k] = static_cast<uint8_t>((idx * 17 + round * 53 + k * 13) & 0xffu);
        }
        size_t cf = build_ack_frame(fbuf, cli.spaces[3].largest_recv_pn, 8 + round, 0);
        cf += build_stream_frame(fbuf + cf, static_cast<uint64_t>(round * 4),
                                 round == 0 ? 64 : 0, app_data, 96, round == 2);
        size_t pkt_len = emit_short_packet(cli, fbuf, cf, dgram);
        a_off = arena_push_dgram(dgram, pkt_len);
        receive_datagram(servers, server_cid_map, cli.active_path.addr, a_off, static_cast<uint32_t>(pkt_len));

        // Server responds with ACK + response stream payload
        size_t sf = build_ack_frame(fbuf, srv.spaces[3].largest_recv_pn, 6 + round, 0);
        sf += build_stream_frame(fbuf + sf, static_cast<uint64_t>(round * 4), 0, app_data, 64, true);
        pkt_len = emit_short_packet(srv, fbuf, sf, dgram);
        a_off = arena_push_dgram(dgram, pkt_len);
        receive_datagram(clients, client_cid_map, srv.active_path.addr, a_off, static_cast<uint32_t>(pkt_len));
    }

    // 7. RFC 9369 Key Update ("quicv2 ku" key phase 0 -> 1) on both endpoints
    perform_key_update(cli);
    perform_key_update(srv);

    // 8. Active Connection Migration + CID Rotation + Path Validation (PATH_CHALLENGE / PATH_RESPONSE)
    // Client switches to a new NAT/Wi-Fi->5G IPv4:port, rotates peer_cid to backup_cids[1], retires old CID 0!
    Tuple4 new_cli_addr = { 0xac100001u + idx, 0xc6336401u, static_cast<uint16_t>(52000 + idx), 443 };
    cli.active_path.addr = new_cli_addr;
    cli.peer_cid = cli.backup_cids[1];
    uint8_t challenge[8];
    for (int k = 0; k < 8; ++k) challenge[k] = static_cast<uint8_t>(0xa0u + idx + k);
    memcpy(cli.migrating_path.challenge_data, challenge, 8);
    memcpy(srv.migrating_path.challenge_data, challenge, 8);

    size_t mf = build_path_challenge_frame(fbuf, challenge);
    mf += build_retire_cid_frame(fbuf + mf, 0);
    size_t mlen = emit_short_packet(cli, fbuf, mf, dgram);
    a_off = arena_push_dgram(dgram, mlen);
    receive_datagram(servers, server_cid_map, new_cli_addr, a_off, static_cast<uint32_t>(mlen));

    // Server verifies 3x anti-amplification budget before replying with PATH_RESPONSE + PATH_CHALLENGE
    uint32_t amp_budget = srv.migrating_path.bytes_received * 3u;
    int32_t amp_rc = quic_guarded_check(GUARD_AMPLIFICATION, 128, static_cast<int32_t>(amp_budget));
    if (amp_rc == 0) {
        size_t prf = build_path_response_frame(fbuf, srv.migrating_path.challenge_data);
        prf += build_path_challenge_frame(fbuf + prf, challenge);
        size_t prlen = emit_short_packet(srv, fbuf, prf, dgram);
        a_off = arena_push_dgram(dgram, prlen);
        receive_datagram(clients, client_cid_map, srv.active_path.addr, a_off, static_cast<uint32_t>(prlen));
        // Client echoes server's PATH_RESPONSE -> migration complete!
        size_t echo_f = build_path_response_frame(fbuf, challenge);
        size_t elen = emit_short_packet(cli, fbuf, echo_f, dgram);
        a_off = arena_push_dgram(dgram, elen);
        receive_datagram(servers, server_cid_map, new_cli_addr, a_off, static_cast<uint32_t>(elen));
        server_cid_map.remove(srv.local_cid);
        srv.local_cid = srv.backup_cids[1];
        stats.path_migrations_ok++;
    }

    // 9. Adversarial Fault Injection (exercising all 5 Wasm 3.0 exception tags!)
    if ((idx & 3u) == 0) {
        // (a) Tampered AEAD tag on 1-RTT packet -> catches $tag_aead_decrypt_fail
        size_t cf = build_ack_frame(fbuf, 1, 1, 0);
        size_t bad_len = emit_short_packet(cli, fbuf, cf, dgram);
        dgram[bad_len - 1] ^= 0xffu;
        a_off = arena_push_dgram(dgram, bad_len);
        receive_datagram(servers, server_cid_map, new_cli_addr, a_off, static_cast<uint32_t>(bad_len));

        // (b) Wrong QUIC version (v1 instead of v2) -> catches $tag_version_mismatch
        uint8_t bad_ver[64] = {};
        bad_ver[0] = 0xd1;
        put_be32(bad_ver + 1, QUIC_VERSION_1);
        a_off = arena_push_dgram(bad_ver, sizeof(bad_ver));
        receive_datagram(servers, server_cid_map, new_cli_addr, a_off, sizeof(bad_ver));

        // (c) Tampered Retry Integrity Tag -> catches $tag_retry_tag_invalid
        uint8_t bad_retry[128];
        size_t brlen = emit_retry_packet(srv, srv.local_cid, cli.local_cid, bad_retry);
        bad_retry[brlen - 3] ^= 0x55u;
        receive_retry(cli, srv.local_cid, bad_retry, brlen);

        // (d) Anti-amplification overflow probe -> catches $tag_amplification_lim
        if (quic_guarded_check(GUARD_AMPLIFICATION, 4096, 1200) != 0) {
            stats.faults_caught_exn++;
        }
    }

    // 10. Graceful CONNECTION_CLOSE
    size_t cl_f = build_conn_close_frame(fbuf, 0);
    size_t cl_len = emit_short_packet(cli, fbuf, cl_f, dgram);
    a_off = arena_push_dgram(dgram, cl_len);
    receive_datagram(servers, server_cid_map, new_cli_addr, a_off, static_cast<uint32_t>(cl_len));
}

uint64_t QuicV2Engine::compute_digest() const {
    uint64_t h = quic_arenas_digest();
    h = glorp_fnv1a64_u64(h, stats.packets_protected);
    h = glorp_fnv1a64_u64(h, stats.packets_unprotected);
    h = glorp_fnv1a64_u64(h, stats.coalesced_datagrams);
    h = glorp_fnv1a64_u64(h, stats.retry_packets_verified);
    h = glorp_fnv1a64_u64(h, stats.zero_rtt_packets_ok);
    h = glorp_fnv1a64_u64(h, stats.path_migrations_ok);
    h = glorp_fnv1a64_u64(h, stats.key_updates_ok);
    h = glorp_fnv1a64_u64(h, stats.faults_caught_exn);
    h = glorp_fnv1a64_u64(h, server_cid_map.lookups ^ (static_cast<uint64_t>(server_cid_map.probes) << 32));

    ConnId active_cids[MAX_CONNS];
    for (size_t i = 0; i < MAX_CONNS; ++i) {
        active_cids[i] = servers[i].local_cid;
        h = glorp_fnv1a64_u64(h, clients[i].state_digest);
        h = glorp_fnv1a64_u64(h, servers[i].state_digest);
        h = glorp_fnv1a64_u64(h, servers[i].conn_data_rx);
        h = glorp_fnv1a64_u64(h, servers[i].frames_decoded);
        h = glorp_fnv1a64_u64(h, servers[i].retired_cid_count);
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(servers[i].active_path.smoothed_rtt_ms * 1000.0f));
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(servers[i].active_path.cwnd_bytes));
    }
    h = glorp_fnv1a64_u64(h, simd_cid_batch_fingerprint(active_cids, MAX_CONNS));
    return h;
}

} // namespace quicv2
