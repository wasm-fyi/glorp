#pragma once

#include "tcp_types.hpp"
#include "sack_scoreboard.hpp"

namespace tcp {

constexpr size_t RETX_RING_CAP = 64;
constexpr size_t RX_OOH_CAP = 32;
constexpr size_t TX_QUEUE_CAP = 16;

struct RetxSlot {
    bool active = false;
    uint64_t first_tx_us = 0;
    uint64_t last_tx_us = 0;
    uint8_t tx_count = 0;
    TcpSegment seg{};
};

struct RxOohSlot {
    bool active = false;
    uint32_t seq = 0;
    uint16_t len = 0;
    uint8_t data[MAX_SEG_PAYLOAD]{};
};

struct TcpEndpoint {
    TcpState state = TcpState::CLOSED;
    uint32_t local_ip = 0x0A000001U;
    uint32_t remote_ip = 0x0A000002U;
    uint16_t local_port = 0;
    uint16_t remote_port = 0;

    // Send sequence space (RFC 9293 Section 3.3.1)
    uint32_t iss = 0;
    uint32_t snd_una = 0;
    uint32_t snd_nxt = 0;
    uint16_t snd_wnd = 32768;
    uint16_t mss = 256;
    uint8_t wscale = 4;
    bool sack_enabled = true;

    // Receive sequence space
    uint32_t irs = 0;
    uint32_t rcv_nxt = 0;
    uint16_t rcv_wnd = 32768;
    bool fin_received = false;
    uint32_t fin_seq = 0;

    // PAWS & RFC 7323 timestamps
    bool ts_enabled = true;
    uint32_t ts_recent = 0;
    uint32_t last_ack_sent = 0;

    // RFC 6298 RTT/RTO state
    bool rtt_measured = false;
    uint32_t srtt_us = 0;
    uint32_t rttvar_us = 0;
    uint32_t rto_us = 200000; // Initial RTO 200ms
    uint8_t rto_backoff = 0;
    uint64_t rto_deadline_us = 0;
    uint64_t time_wait_deadline_us = 0;

    // Fast retransmit / SACK scoreboard
    uint32_t dup_acks = 0;
    SackScoreboard scoreboard{};
    SackBlock rx_recent_sacks[MAX_SACK_BLOCKS]{};
    uint8_t rx_recent_sack_count = 0;

    // Retransmit circular buffer & Out-of-order receive buffer
    RetxSlot retx_ring[RETX_RING_CAP]{};
    size_t retx_head = 0;
    size_t retx_count = 0;
    RxOohSlot rx_ooh[RX_OOH_CAP]{};

    // Outbound wire queue
    TcpSegment out_q[TX_QUEUE_CAP]{};
    size_t out_head = 0;
    size_t out_count = 0;

    // Stream digest & counters
    uint64_t rx_stream_hash = 0;
    uint32_t rx_stream_bytes = 0;
    uint32_t segments_rx = 0;
    uint32_t segments_tx = 0;
    uint32_t paws_drops = 0;
    uint32_t dup_drops = 0;
    uint32_t fast_retx_count = 0;
    uint32_t rto_retx_count = 0;
    uint32_t state_transitions = 0;

    void init(uint32_t l_ip, uint16_t l_port, uint32_t r_ip, uint16_t r_port, uint32_t init_iss);
    void transition(TcpState next);

    bool listen();
    bool connect(uint64_t now_us);
    bool send_data(const uint8_t* data, size_t len, uint64_t now_us);
    bool close(uint64_t now_us);

    void on_segment(const TcpSegment& seg, uint64_t now_us);
    void on_timer(uint64_t now_us);

    bool pop_tx_segment(TcpSegment& out_seg);

private:
    void queue_tx(const TcpSegment& seg, uint64_t now_us, bool track_retx);
    void send_ctl(uint8_t flags, uint32_t seq, uint32_t ack, uint64_t now_us, bool is_syn_opts);
    void update_rto(uint32_t rtt_sample_us);
    void process_ack(uint32_t ack_num, const TcpOptions& opts, uint64_t now_us);
    void deliver_payload(const TcpSegment& seg, uint64_t now_us);
    void record_rx_sack_order(uint32_t left, uint32_t right);
    void retransmit_first_unacked(uint64_t now_us, bool is_rto);
};

} // namespace tcp
