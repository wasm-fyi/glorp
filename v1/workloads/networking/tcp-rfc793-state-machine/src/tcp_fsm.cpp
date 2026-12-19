#include "tcp_fsm.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace tcp {

void TcpEndpoint::init(uint32_t l_ip, uint16_t l_port, uint32_t r_ip, uint16_t r_port, uint32_t init_iss) {
    memset(this, 0, sizeof(TcpEndpoint));
    local_ip = l_ip;
    remote_ip = r_ip;
    local_port = l_port;
    remote_port = r_port;
    iss = init_iss;
    snd_una = init_iss;
    snd_nxt = init_iss;
    snd_wnd = 32768;
    mss = 256;
    wscale = 4;
    sack_enabled = true;
    rcv_wnd = 32768;
    ts_enabled = true;
    rto_us = 200000;
    rx_stream_hash = glorp_fnv1a64_init();
}

void TcpEndpoint::transition(TcpState next) {
    if (state != next) {
        state = next;
        state_transitions++;
    }
}

bool TcpEndpoint::listen() {
    if (state != TcpState::CLOSED) return false;
    transition(TcpState::LISTEN);
    return true;
}

bool TcpEndpoint::connect(uint64_t now_us) {
    if (state != TcpState::CLOSED) return false;
    snd_una = iss;
    snd_nxt = iss + 1;
    transition(TcpState::SYN_SENT);
    send_ctl(FLAG_SYN, iss, 0, now_us, true);
    return true;
}

void TcpEndpoint::queue_tx(const TcpSegment& seg, uint64_t now_us, bool track_retx) {
    if (out_count < TX_QUEUE_CAP) {
        out_q[(out_head + out_count) % TX_QUEUE_CAP] = seg;
        out_count++;
    }
    segments_tx++;
    last_ack_sent = seg.ack;

    if (track_retx && seg.seg_len() > 0 && retx_count < RETX_RING_CAP) {
        size_t idx = (retx_head + retx_count) % RETX_RING_CAP;
        RetxSlot& slot = retx_ring[idx];
        slot.active = true;
        slot.first_tx_us = now_us;
        slot.last_tx_us = now_us;
        slot.tx_count = 1;
        slot.seg = seg;
        retx_count++;
        if (rto_deadline_us == 0) {
            rto_deadline_us = now_us + rto_us;
        }
    }
}

void TcpEndpoint::send_ctl(uint8_t flags, uint32_t seq, uint32_t ack, uint64_t now_us, bool is_syn_opts) {
    TcpSegment seg{};
    seg.src_port = local_port;
    seg.dst_port = remote_port;
    seg.seq = seq;
    seg.ack = ack;
    seg.flags = flags;
    seg.window = rcv_wnd;

    if (is_syn_opts) {
        seg.opts.has_mss = true;
        seg.opts.mss = mss;
        seg.opts.has_wscale = true;
        seg.opts.wscale = wscale;
        seg.opts.sack_permitted = sack_enabled;
    }
    if (ts_enabled) {
        seg.opts.has_ts = true;
        seg.opts.ts_val = static_cast<uint32_t>((now_us / 1000ULL) + 1000ULL);
        seg.opts.ts_ecr = ts_recent;
    }
    if (sack_enabled && (flags & FLAG_ACK) && rx_recent_sack_count > 0 && !(flags & FLAG_SYN)) {
        seg.opts.sack_count = rx_recent_sack_count;
        for (uint8_t i = 0; i < rx_recent_sack_count; i++) {
            seg.opts.sacks[i] = rx_recent_sacks[i];
        }
    }

    bool track = (flags & (FLAG_SYN | FLAG_FIN)) != 0;
    queue_tx(seg, now_us, track);
}

bool TcpEndpoint::pop_tx_segment(TcpSegment& out_seg) {
    if (out_count == 0) return false;
    out_seg = out_q[out_head];
    out_head = (out_head + 1) % TX_QUEUE_CAP;
    out_count--;
    return true;
}

bool TcpEndpoint::send_data(const uint8_t* data, size_t len, uint64_t now_us) {
    if ((state != TcpState::ESTABLISHED && state != TcpState::CLOSE_WAIT) || !data || len == 0) {
        return false;
    }
    size_t off = 0;
    while (off < len) {
        size_t chunk = len - off;
        if (chunk > mss) chunk = mss;
        if (chunk > MAX_SEG_PAYLOAD) chunk = MAX_SEG_PAYLOAD;

        TcpSegment seg{};
        seg.src_port = local_port;
        seg.dst_port = remote_port;
        seg.seq = snd_nxt;
        seg.ack = rcv_nxt;
        seg.flags = FLAG_ACK | FLAG_PSH;
        seg.window = rcv_wnd;
        seg.payload_len = static_cast<uint16_t>(chunk);
        memcpy(seg.payload, data + off, chunk);
        if (ts_enabled) {
            seg.opts.has_ts = true;
            seg.opts.ts_val = static_cast<uint32_t>((now_us / 1000ULL) + 1000ULL);
            seg.opts.ts_ecr = ts_recent;
        }

        snd_nxt += static_cast<uint32_t>(chunk);
        queue_tx(seg, now_us, true);
        off += chunk;
    }
    return true;
}

bool TcpEndpoint::close(uint64_t now_us) {
    if (state == TcpState::ESTABLISHED) {
        uint32_t fin_s = snd_nxt++;
        transition(TcpState::FIN_WAIT_1);
        send_ctl(FLAG_FIN | FLAG_ACK, fin_s, rcv_nxt, now_us, false);
        return true;
    }
    if (state == TcpState::CLOSE_WAIT) {
        uint32_t fin_s = snd_nxt++;
        transition(TcpState::LAST_ACK);
        send_ctl(FLAG_FIN | FLAG_ACK, fin_s, rcv_nxt, now_us, false);
        return true;
    }
    if (state == TcpState::SYN_SENT || state == TcpState::LISTEN) {
        transition(TcpState::CLOSED);
        return true;
    }
    return false;
}

void TcpEndpoint::update_rto(uint32_t rtt_sample_us) {
    if (rtt_sample_us < 1000U) rtt_sample_us = 1000U;
    if (!rtt_measured) {
        rtt_measured = true;
        srtt_us = rtt_sample_us;
        rttvar_us = rtt_sample_us / 2U;
    } else {
        uint32_t diff = (srtt_us > rtt_sample_us) ? (srtt_us - rtt_sample_us) : (rtt_sample_us - srtt_us);
        rttvar_us = (3U * rttvar_us + diff) / 4U;
        srtt_us = (7U * srtt_us + rtt_sample_us) / 8U;
    }
    uint32_t cand = srtt_us + ((rttvar_us * 4U > 50000U) ? (rttvar_us * 4U) : 50000U);
    if (cand < 200000U) cand = 200000U;
    if (cand > 60000000U) cand = 60000000U;
    rto_us = cand;
    rto_backoff = 0;
}

void TcpEndpoint::retransmit_first_unacked(uint64_t now_us, bool is_rto) {
    for (size_t i = 0; i < retx_count; i++) {
        size_t idx = (retx_head + i) % RETX_RING_CAP;
        RetxSlot& slot = retx_ring[idx];
        if (!slot.active) continue;
        uint32_t seg_end = slot.seg.seq + slot.seg.seg_len();
        if (!is_rto && scoreboard.is_covered(slot.seg.seq, seg_end)) {
            continue;
        }
        slot.tx_count++;
        slot.last_tx_us = now_us;
        TcpSegment tx = slot.seg;
        tx.ack = rcv_nxt;
        if (ts_enabled) {
            tx.opts.has_ts = true;
            tx.opts.ts_val = static_cast<uint32_t>((now_us / 1000ULL) + 1000ULL);
            tx.opts.ts_ecr = ts_recent;
        }
        queue_tx(tx, now_us, false);
        if (is_rto) {
            rto_retx_count++;
        } else {
            fast_retx_count++;
        }
        break;
    }
}

void TcpEndpoint::process_ack(uint32_t ack_num, const TcpOptions& opts, uint64_t now_us) {
    // Update SACK scoreboard if SACK blocks present
    if (sack_enabled && opts.sack_count > 0) {
        for (uint8_t i = 0; i < opts.sack_count; i++) {
            scoreboard.record_block(opts.sacks[i].left, opts.sacks[i].right, snd_una, snd_nxt);
        }
    }

    if (seq_gt(ack_num, snd_una) && seq_leq(ack_num, snd_nxt)) {
        snd_una = ack_num;
        dup_acks = 0;
        scoreboard.advance_una(snd_una);

        // Retire acknowledged segments from retx_ring & sample RTT (Karn's algorithm)
        while (retx_count > 0) {
            RetxSlot& head = retx_ring[retx_head];
            uint32_t seg_end = head.seg.seq + head.seg.seg_len();
            if (seq_leq(seg_end, snd_una)) {
                if (head.tx_count == 1 && now_us >= head.first_tx_us) {
                    update_rto(static_cast<uint32_t>(now_us - head.first_tx_us));
                }
                head.active = false;
                retx_head = (retx_head + 1) % RETX_RING_CAP;
                retx_count--;
            } else {
                break;
            }
        }

        if (retx_count == 0) {
            rto_deadline_us = 0;
            rto_backoff = 0;
        } else {
            rto_deadline_us = now_us + rto_us;
        }
    } else if (ack_num == snd_una && seq_lt(snd_una, snd_nxt)) {
        dup_acks++;
        // RFC 6675 / RFC 5681: Fast retransmit on 3 dup ACKs or sufficient SACKed bytes ahead
        if (dup_acks == 3 || scoreboard.bytes_sacked_after(snd_una) >= static_cast<uint32_t>(mss) * 2U) {
            retransmit_first_unacked(now_us, false);
        }
    }
}

void TcpEndpoint::record_rx_sack_order(uint32_t left, uint32_t right) {
    if (!seq_lt(left, right)) return;
    // Shift in most-recent SACK block at index 0, merging if contiguous/overlapping
    SackBlock nb{left, right};
    SackBlock tmp[MAX_SACK_BLOCKS]{};
    size_t tcnt = 0;
    tmp[tcnt++] = nb;

    for (uint8_t i = 0; i < rx_recent_sack_count && tcnt < MAX_SACK_BLOCKS; i++) {
        SackBlock old = rx_recent_sacks[i];
        if (seq_leq(old.right, nb.left) || seq_geq(old.left, nb.right)) {
            if (old.right == nb.left) {
                tmp[0].left = old.left;
                nb = tmp[0];
            } else if (nb.right == old.left) {
                tmp[0].right = old.right;
                nb = tmp[0];
            } else {
                tmp[tcnt++] = old;
            }
        }
    }
    rx_recent_sack_count = static_cast<uint8_t>(tcnt);
    for (size_t i = 0; i < tcnt; i++) {
        rx_recent_sacks[i] = tmp[i];
    }
}

void TcpEndpoint::deliver_payload(const TcpSegment& seg, uint64_t now_us) {
    if (seg.payload_len == 0 && !(seg.flags & FLAG_FIN)) return;

    uint32_t seg_seq = seg.seq;
    uint32_t seg_len = seg.payload_len;

    if (seg_len > 0) {
        if (seq_leq(seg_seq, rcv_nxt)) {
            uint32_t overlap = rcv_nxt - seg_seq;
            if (overlap < seg_len) {
                size_t new_len = static_cast<size_t>(seg_len - overlap);
                rx_stream_hash = glorp_fnv1a64_bytes(rx_stream_hash, seg.payload + overlap, new_len);
                rx_stream_bytes += static_cast<uint32_t>(new_len);
                rcv_nxt += static_cast<uint32_t>(new_len);
            } else {
                dup_drops++;
            }

            // Drain any contiguous out-of-order segments from rx_ooh
            bool progressed = true;
            while (progressed) {
                progressed = false;
                for (size_t i = 0; i < RX_OOH_CAP; i++) {
                    RxOohSlot& sl = rx_ooh[i];
                    if (!sl.active) continue;
                    uint32_t sl_end = sl.seq + sl.len;
                    if (seq_leq(sl_end, rcv_nxt)) {
                        sl.active = false;
                        continue;
                    }
                    if (seq_leq(sl.seq, rcv_nxt)) {
                        uint32_t ov = rcv_nxt - sl.seq;
                        size_t rem = static_cast<size_t>(sl.len - ov);
                        rx_stream_hash = glorp_fnv1a64_bytes(rx_stream_hash, sl.data + ov, rem);
                        rx_stream_bytes += static_cast<uint32_t>(rem);
                        rcv_nxt += static_cast<uint32_t>(rem);
                        sl.active = false;
                        progressed = true;
                    }
                }
            }

            // Prune rx_recent_sacks covered by rcv_nxt
            uint8_t keep = 0;
            for (uint8_t i = 0; i < rx_recent_sack_count; i++) {
                if (seq_gt(rx_recent_sacks[i].right, rcv_nxt)) {
                    rx_recent_sacks[keep++] = rx_recent_sacks[i];
                }
            }
            rx_recent_sack_count = keep;
        } else {
            // Out-of-order segment: buffer and record SACK block
            bool stored = false;
            for (size_t i = 0; i < RX_OOH_CAP; i++) {
                if (rx_ooh[i].active && rx_ooh[i].seq == seg_seq && rx_ooh[i].len == seg_len) {
                    stored = true;
                    break;
                }
            }
            if (!stored) {
                for (size_t i = 0; i < RX_OOH_CAP; i++) {
                    if (!rx_ooh[i].active) {
                        rx_ooh[i].active = true;
                        rx_ooh[i].seq = seg_seq;
                        rx_ooh[i].len = seg.payload_len;
                        memcpy(rx_ooh[i].data, seg.payload, seg.payload_len);
                        break;
                    }
                }
            }
            record_rx_sack_order(seg_seq, seg_seq + seg_len);
        }
    }

    if (seg.flags & FLAG_FIN) {
        uint32_t fseq = seg_seq + seg_len;
        fin_received = true;
        fin_seq = fseq;
        if (rcv_nxt == fseq) {
            rcv_nxt++;
        }
    }

    // Send ACK (pure ACK or SACK)
    send_ctl(FLAG_ACK, snd_nxt, rcv_nxt, now_us, false);
}

void TcpEndpoint::on_segment(const TcpSegment& seg, uint64_t now_us) {
    segments_rx++;

    if (state == TcpState::CLOSED) {
        if (!(seg.flags & FLAG_RST)) {
            if (seg.flags & FLAG_ACK) {
                send_ctl(FLAG_RST, seg.ack, 0, now_us, false);
            } else {
                send_ctl(FLAG_RST | FLAG_ACK, 0, seg.seq + seg.seg_len(), now_us, false);
            }
        }
        return;
    }

    if (state == TcpState::LISTEN) {
        if (seg.flags & FLAG_RST) return;
        if (seg.flags & FLAG_ACK) {
            send_ctl(FLAG_RST, seg.ack, 0, now_us, false);
            return;
        }
        if (seg.flags & FLAG_SYN) {
            irs = seg.seq;
            rcv_nxt = seg.seq + 1;
            if (seg.opts.has_mss && seg.opts.mss < mss) mss = seg.opts.mss;
            sack_enabled = sack_enabled && seg.opts.sack_permitted;
            if (seg.opts.has_ts) {
                ts_enabled = true;
                ts_recent = seg.opts.ts_val;
            }
            snd_una = iss;
            snd_nxt = iss + 1;
            transition(TcpState::SYN_RECEIVED);
            send_ctl(FLAG_SYN | FLAG_ACK, iss, rcv_nxt, now_us, true);
        }
        return;
    }

    if (state == TcpState::SYN_SENT) {
        if (seg.flags & FLAG_ACK) {
            if (seq_leq(seg.ack, iss) || seq_gt(seg.ack, snd_nxt)) {
                if (!(seg.flags & FLAG_RST)) {
                    send_ctl(FLAG_RST, seg.ack, 0, now_us, false);
                }
                return;
            }
        }
        if (seg.flags & FLAG_RST) {
            if (seg.flags & FLAG_ACK) {
                transition(TcpState::CLOSED);
            }
            return;
        }
        if (seg.flags & FLAG_SYN) {
            irs = seg.seq;
            rcv_nxt = seg.seq + 1;
            if (seg.opts.has_mss && seg.opts.mss < mss) mss = seg.opts.mss;
            sack_enabled = sack_enabled && seg.opts.sack_permitted;
            if (seg.opts.has_ts) {
                ts_enabled = true;
                ts_recent = seg.opts.ts_val;
            }
            if (seg.flags & FLAG_ACK) {
                process_ack(seg.ack, seg.opts, now_us);
                transition(TcpState::ESTABLISHED);
                send_ctl(FLAG_ACK, snd_nxt, rcv_nxt, now_us, false);
            } else {
                // Simultaneous open (RFC 9293 Section 3.5)
                transition(TcpState::SYN_RECEIVED);
                send_ctl(FLAG_SYN | FLAG_ACK, iss, rcv_nxt, now_us, true);
            }
        }
        return;
    }

    // RFC 7323 Section 5.2 PAWS check on synchronized states
    if (ts_enabled && seg.opts.has_ts && !(seg.flags & FLAG_RST)) {
        if (ts_recent != 0 && seq_lt(seg.opts.ts_val, ts_recent)) {
            paws_drops++;
            send_ctl(FLAG_ACK, snd_nxt, rcv_nxt, now_us, false);
            return;
        }
        if (seq_leq(seg.seq, last_ack_sent)) {
            ts_recent = seg.opts.ts_val;
        }
    }

    if (seg.flags & FLAG_RST) {
        transition(TcpState::CLOSED);
        retx_count = 0;
        rto_deadline_us = 0;
        return;
    }

    if (seg.flags & FLAG_ACK) {
        process_ack(seg.ack, seg.opts, now_us);
    }

    switch (state) {
        case TcpState::SYN_RECEIVED:
            if ((seg.flags & FLAG_ACK) && seq_geq(seg.ack, snd_una)) {
                transition(TcpState::ESTABLISHED);
                if (seg.payload_len > 0 || (seg.flags & FLAG_FIN)) {
                    deliver_payload(seg, now_us);
                    if (fin_received && rcv_nxt == fin_seq + 1) {
                        transition(TcpState::CLOSE_WAIT);
                    }
                }
            }
            break;

        case TcpState::ESTABLISHED:
            deliver_payload(seg, now_us);
            if (fin_received && rcv_nxt == fin_seq + 1) {
                transition(TcpState::CLOSE_WAIT);
            }
            break;

        case TcpState::FIN_WAIT_1:
            deliver_payload(seg, now_us);
            if (snd_una == snd_nxt && fin_received && rcv_nxt == fin_seq + 1) {
                transition(TcpState::TIME_WAIT);
                time_wait_deadline_us = now_us + 400000ULL;
            } else if (snd_una == snd_nxt) {
                transition(TcpState::FIN_WAIT_2);
            } else if (fin_received && rcv_nxt == fin_seq + 1) {
                // Simultaneous close
                transition(TcpState::CLOSING);
            }
            break;

        case TcpState::FIN_WAIT_2:
            deliver_payload(seg, now_us);
            if (fin_received && rcv_nxt == fin_seq + 1) {
                transition(TcpState::TIME_WAIT);
                time_wait_deadline_us = now_us + 400000ULL;
            }
            break;

        case TcpState::CLOSING:
            if (snd_una == snd_nxt) {
                transition(TcpState::TIME_WAIT);
                time_wait_deadline_us = now_us + 400000ULL;
            }
            break;

        case TcpState::LAST_ACK:
            if (snd_una == snd_nxt) {
                transition(TcpState::CLOSED);
            }
            break;

        case TcpState::TIME_WAIT:
            if (seg.flags & FLAG_FIN) {
                send_ctl(FLAG_ACK, snd_nxt, rcv_nxt, now_us, false);
                time_wait_deadline_us = now_us + 400000ULL;
            }
            break;

        default:
            break;
    }
}

void TcpEndpoint::on_timer(uint64_t now_us) {
    if (state == TcpState::TIME_WAIT && time_wait_deadline_us != 0 && now_us >= time_wait_deadline_us) {
        transition(TcpState::CLOSED);
        time_wait_deadline_us = 0;
        return;
    }

    if (rto_deadline_us != 0 && now_us >= rto_deadline_us && retx_count > 0) {
        retransmit_first_unacked(now_us, true);
        if (rto_backoff < 6) {
            rto_backoff++;
        }
        uint32_t backed_off = rto_us << rto_backoff;
        if (backed_off > 60000000U) backed_off = 60000000U;
        rto_deadline_us = now_us + backed_off;
    }
}

} // namespace tcp
