#include "glorp_shim.h"
#include "tcp_types.hpp"
#include "tcp_wire.hpp"
#include "sack_scoreboard.hpp"
#include "tcp_fsm.hpp"
#include "xxhash.h"
#include <string.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

namespace {

using namespace tcp;

constexpr uint32_t IP_A = 0x0A010001U;
constexpr uint32_t IP_B = 0x0A010002U;

struct WireEvent {
    bool active = false;
    bool to_b = true;
    uint64_t deliver_us = 0;
    size_t len = 0;
    uint8_t wire[MAX_WIRE_SEG]{};
};

void pump_link(TcpEndpoint& a, TcpEndpoint& b, WireEvent* q, size_t qcap, uint64_t now_us, XXH64_state_t* hasher, uint64_t& rng, bool allow_loss) {
    TcpSegment seg{};
    while (a.pop_tx_segment(seg)) {
        uint64_t r = glorp_splitmix64(&rng);
        // Drop ~12% of data segments when loss enabled (never drop pure handshake/FIN in deterministic pump unless desired)
        bool is_data = (seg.payload_len > 0);
        if (allow_loss && is_data && (r % 8U) == 0U) {
            continue;
        }
        for (size_t i = 0; i < qcap; i++) {
            if (!q[i].active) {
                size_t wlen = encode_tcp_segment(seg, a.local_ip, a.remote_ip, q[i].wire, MAX_WIRE_SEG);
                if (wlen > 0) {
                    q[i].active = true;
                    q[i].to_b = true;
                    q[i].deliver_us = now_us + 10000ULL + ((r >> 8) % 25000ULL);
                    q[i].len = wlen;
                    XXH64_update(hasher, q[i].wire, wlen);
                }
                break;
            }
        }
    }
    while (b.pop_tx_segment(seg)) {
        uint64_t r = glorp_splitmix64(&rng);
        for (size_t i = 0; i < qcap; i++) {
            if (!q[i].active) {
                size_t wlen = encode_tcp_segment(seg, b.local_ip, b.remote_ip, q[i].wire, MAX_WIRE_SEG);
                if (wlen > 0) {
                    q[i].active = true;
                    q[i].to_b = false;
                    q[i].deliver_us = now_us + 10000ULL + ((r >> 8) % 12000ULL);
                    q[i].len = wlen;
                    XXH64_update(hasher, q[i].wire, wlen);
                }
                break;
            }
        }
    }
}

bool run_known_answer_tests(TcpEndpoint& p1, TcpEndpoint& p2) {
    // 1. Wire encode/decode + RFC 1071 checksum verification + bit-flip detection
    TcpSegment orig{};
    orig.src_port = 49152;
    orig.dst_port = 443;
    orig.seq = 0xFFFFFFF8U;
    orig.ack = 0x00000040U;
    orig.flags = FLAG_ACK | FLAG_PSH;
    orig.window = 32768;
    orig.opts.has_ts = true;
    orig.opts.ts_val = 123456;
    orig.opts.ts_ecr = 654321;
    orig.opts.sack_count = 2;
    orig.opts.sacks[0] = SackBlock{0x00000050U, 0x00000150U};
    orig.opts.sacks[1] = SackBlock{0x00000250U, 0x00000350U};
    orig.payload_len = 16;
    for (uint16_t i = 0; i < 16; i++) orig.payload[i] = static_cast<uint8_t>(i + 1);

    uint8_t wire[MAX_WIRE_SEG]{};
    size_t wlen = encode_tcp_segment(orig, IP_A, IP_B, wire, sizeof(wire));
    if (wlen == 0) return false;

    TcpSegment dec{};
    if (!decode_tcp_segment(wire, wlen, IP_A, IP_B, dec, true)) return false;
    if (dec.seq != 0xFFFFFFF8U || dec.opts.sack_count != 2 || dec.payload_len != 16) return false;

    // Flip 1 bit -> checksum MUST fail
    wire[wlen - 1] ^= 0x01U;
    if (decode_tcp_segment(wire, wlen, IP_A, IP_B, dec, true)) return false;

    // 2. SACK Scoreboard interval coalescing across 32-bit wraparound
    SackScoreboard sb;
    sb.reset();
    uint32_t una = 0xFFFFFF00U;
    uint32_t nxt = 0x00000300U; // 1024 bytes in flight across wrap
    sb.record_block(0xFFFFFF80U, 0x00000080U, una, nxt); // 256 B
    sb.record_block(0x00000100U, 0x00000200U, una, nxt); // 256 B
    sb.record_block(0x00000080U, 0x00000100U, una, nxt); // bridges both -> single [0xFFFFFF80, 0x00000200) = 640 B
    if (sb.interval_count() != 1 || sb.total_sacked_bytes() != 640U) return false;
    sb.advance_una(0x00000000U);
    if (sb.total_sacked_bytes() != 512U) return false;

    // 3. Exercise all 11 TCP states:
    //    (a) Simultaneous open (CLOSED -> SYN_SENT -> SYN_RECEIVED -> ESTABLISHED)
    //    (b) Simultaneous close (ESTABLISHED -> FIN_WAIT_1 -> CLOSING -> TIME_WAIT -> CLOSED)
    //    (c) Standard active/passive open + close (LISTEN -> SYN_RECEIVED -> ESTABLISHED -> CLOSE_WAIT -> LAST_ACK -> CLOSED; FIN_WAIT_1 -> FIN_WAIT_2 -> TIME_WAIT -> CLOSED)
    p1.init(IP_A, 10001, IP_B, 10002, 0xFFFFFFF0U);
    p2.init(IP_B, 10002, IP_A, 10001, 0x7FFFFFF0U);
    p1.connect(1000);
    p2.connect(1000);
    if (p1.state != TcpState::SYN_SENT || p2.state != TcpState::SYN_SENT) return false;

    TcpSegment s1{}, s2{};
    p1.pop_tx_segment(s1);
    p2.pop_tx_segment(s2);
    p2.on_segment(s1, 2000);
    p1.on_segment(s2, 2000);
    if (p1.state != TcpState::SYN_RECEIVED || p2.state != TcpState::SYN_RECEIVED) return false;

    p1.pop_tx_segment(s1);
    p2.pop_tx_segment(s2);
    p2.on_segment(s1, 3000);
    p1.on_segment(s2, 3000);
    if (p1.state != TcpState::ESTABLISHED || p2.state != TcpState::ESTABLISHED) return false;

    // PAWS rejection test: send segment with TSval < ts_recent
    TcpSegment stale{};
    stale.src_port = 10002;
    stale.dst_port = 10001;
    stale.seq = p1.rcv_nxt;
    stale.ack = p1.snd_nxt;
    stale.flags = FLAG_ACK | FLAG_PSH;
    stale.opts.has_ts = true;
    stale.opts.ts_val = 1; // older than ts_recent
    stale.payload_len = 4;
    p1.on_segment(stale, 4000);
    if (p1.paws_drops != 1) return false;
    TcpSegment dup_ack{};
    p1.pop_tx_segment(dup_ack);

    // Simultaneous close -> FIN_WAIT_1 -> CLOSING -> TIME_WAIT -> CLOSED
    p1.close(5000);
    p2.close(5000);
    if (p1.state != TcpState::FIN_WAIT_1 || p2.state != TcpState::FIN_WAIT_1) return false;
    p1.pop_tx_segment(s1);
    p2.pop_tx_segment(s2);
    p2.on_segment(s1, 6000);
    p1.on_segment(s2, 6000);
    if (p1.state != TcpState::CLOSING || p2.state != TcpState::CLOSING) return false;
    p1.pop_tx_segment(s1);
    p2.pop_tx_segment(s2);
    p2.on_segment(s1, 7000);
    p1.on_segment(s2, 7000);
    if (p1.state != TcpState::TIME_WAIT || p2.state != TcpState::TIME_WAIT) return false;
    p1.on_timer(500000);
    if (p1.state != TcpState::CLOSED) return false;

    // Passive LISTEN + FIN_WAIT_2 + CLOSE_WAIT + LAST_ACK check
    p1.init(IP_A, 20001, IP_B, 80, 1000);
    p2.init(IP_B, 80, IP_A, 20001, 2000);
    p2.listen();
    if (p2.state != TcpState::LISTEN) return false;
    p1.connect(1000);
    p1.pop_tx_segment(s1); p2.on_segment(s1, 2000);
    p2.pop_tx_segment(s2); p1.on_segment(s2, 3000);
    p1.pop_tx_segment(s1); p2.on_segment(s1, 4000);
    if (p1.state != TcpState::ESTABLISHED || p2.state != TcpState::ESTABLISHED) return false;

    p1.close(5000);
    p1.pop_tx_segment(s1); p2.on_segment(s1, 6000);
    if (p2.state != TcpState::CLOSE_WAIT) return false;
    p2.pop_tx_segment(s2); p1.on_segment(s2, 7000);
    if (p1.state != TcpState::FIN_WAIT_2) return false;
    p2.close(8000);
    if (p2.state != TcpState::LAST_ACK) return false;
    p2.pop_tx_segment(s2); p1.on_segment(s2, 9000);
    if (p1.state != TcpState::TIME_WAIT) return false;
    p1.pop_tx_segment(s1); p2.on_segment(s1, 10000);
    if (p2.state != TcpState::CLOSED) return false;

    return true;
}

} // namespace

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    constexpr size_t LINK_Q_CAP = 128;
    TcpEndpoint* client = new TcpEndpoint();
    TcpEndpoint* server = new TcpEndpoint();
    WireEvent* link = static_cast<WireEvent*>(glorp_calloc(LINK_Q_CAP, sizeof(WireEvent)));
    if (!client || !server || !link) return 0xDEAD0002ULL;

    if (!run_known_answer_tests(*client, *server)) {
        return 0xDEAD0001ULL;
    }

    XXH64_state_t* hasher = XXH64_createState();
    XXH64_reset(hasher, 0x7930929300000001ULL);

    uint64_t rng = 0x5AC8793092931234ULL;
    uint8_t payload[256]{};

    // Run 3 full connection lifecycles across 32-bit sequence wraparound
    for (int conn = 0; conn < 3; conn++) {
        uint32_t c_iss = 0xFFFFF800U + static_cast<uint32_t>(conn) * 0x100000U;
        uint32_t s_iss = 0x80000000U + static_cast<uint32_t>(conn) * 0x050000U;
        client->init(IP_A, static_cast<uint16_t>(40000 + conn), IP_B, 443, c_iss);
        server->init(IP_B, 443, IP_A, static_cast<uint16_t>(40000 + conn), s_iss);
        memset(link, 0, sizeof(WireEvent) * LINK_Q_CAP);

        server->listen();
        client->connect(1000ULL);

        uint64_t now_us = 1000ULL;
        bool close_started = false;
        int send_chunks = 0;

        for (int tick = 0; tick < 220; tick++) {
            now_us += 15000ULL;

            if (client->state == TcpState::ESTABLISHED && send_chunks < 28) {
                for (size_t i = 0; i < sizeof(payload); i++) {
                    payload[i] = static_cast<uint8_t>((send_chunks * 37 + i * 13 + conn) & 0xFFU);
                }
                client->send_data(payload, sizeof(payload), now_us);
                send_chunks++;
            } else if (send_chunks >= 28 && !close_started && client->retx_count == 0 && client->state == TcpState::ESTABLISHED) {
                client->close(now_us);
                close_started = true;
            }

            if (server->state == TcpState::CLOSE_WAIT && server->out_count == 0) {
                server->close(now_us);
            }

            pump_link(*client, *server, link, LINK_Q_CAP, now_us, hasher, rng, send_chunks < 28);

            // Deliver due segments in chronological order
            while (true) {
                size_t best = LINK_Q_CAP;
                uint64_t best_t = now_us + 1ULL;
                for (size_t i = 0; i < LINK_Q_CAP; i++) {
                    if (link[i].active && link[i].deliver_us <= now_us && link[i].deliver_us < best_t) {
                        best_t = link[i].deliver_us;
                        best = i;
                    }
                }
                if (best == LINK_Q_CAP) break;

                TcpSegment rx{};
                if (link[best].to_b) {
                    if (decode_tcp_segment(link[best].wire, link[best].len, IP_A, IP_B, rx, true)) {
                        server->on_segment(rx, now_us);
                    }
                } else {
                    if (decode_tcp_segment(link[best].wire, link[best].len, IP_B, IP_A, rx, true)) {
                        client->on_segment(rx, now_us);
                    }
                }
                link[best].active = false;
            }

            client->on_timer(now_us);
            server->on_timer(now_us);
            pump_link(*client, *server, link, LINK_Q_CAP, now_us, hasher, rng, false);

            if (client->state == TcpState::CLOSED && server->state == TcpState::CLOSED && close_started) {
                break;
            }
        }

        if (server->rx_stream_bytes != 28U * 256U) {
            return 0xDEAD0010ULL + static_cast<uint64_t>(conn);
        }

        XXH64_update(hasher, &server->rx_stream_hash, sizeof(uint64_t));
        XXH64_update(hasher, &client->fast_retx_count, sizeof(uint32_t));
        XXH64_update(hasher, &client->rto_retx_count, sizeof(uint32_t));
        XXH64_update(hasher, &client->rto_us, sizeof(uint32_t));
        XXH64_update(hasher, &client->state_transitions, sizeof(uint32_t));
        XXH64_update(hasher, &server->state_transitions, sizeof(uint32_t));
    }

    return XXH64_digest(hasher);
}
