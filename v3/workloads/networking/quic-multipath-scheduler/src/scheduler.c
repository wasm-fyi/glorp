#include "mpquic.h"
#include "xxhash.h"

void mp_conn_init(mp_conn_t *c) {
    memset(c, 0, sizeof(*c));
    // Path 0: Wi-Fi 6 (low RTT, moderate jitter)
    mp_path_init(&c->paths[0], 0u, 11000.0f, 180.0f, 36000u);
    // Path 1: 5G mmWave (higher BW, variable RTT)
    mp_path_init(&c->paths[1], 1u, 16000.0f, 320.0f, 48000u);
    // Path 2: Wired GbE / Tether (stable)
    mp_path_init(&c->paths[2], 2u, 22000.0f, 250.0f, 40000u);
    // Path 3: LTE Backup (higher RTT, lower BW)
    mp_path_init(&c->paths[3], 3u, 44000.0f, 45.0f, 18000u);

    for (uint32_t s = 0; s < MP_NUM_STREAMS; s++) {
        c->streams[s].stream_id = s * 4u;
        c->streams[s].priority = (uint8_t)(s / 2u);
        c->streams[s].queued_bytes = 24000u + s * 12000u;
    }
    c->digest = 14695981039346656037ULL;
}

static void rx_deliver_frame(mp_conn_t *c, uint32_t sid, uint32_t off, uint32_t len, uint64_t now_us) {
    mp_stream_t *st = &c->streams[sid];
    if (off + len <= st->rx_contig_off) {
        return; // duplicate delivery (e.g. redundant RPC copy)
    }
    if (off <= st->rx_contig_off) {
        uint32_t adv = (off + len) - st->rx_contig_off;
        st->rx_contig_off += adv;
        c->total_rx_bytes += adv;
        // Drain contiguous OOO spans
        bool progressed = true;
        while (progressed) {
            progressed = false;
            for (uint32_t i = 0; i < st->ooo_count; i++) {
                uint32_t soff = st->ooo_spans[i];
                uint32_t slen = st->ooo_lens[i];
                if (soff <= st->rx_contig_off) {
                    if (soff + slen > st->rx_contig_off) {
                        uint32_t d = (soff + slen) - st->rx_contig_off;
                        st->rx_contig_off += d;
                        c->total_rx_bytes += d;
                    }
                    st->ooo_spans[i] = st->ooo_spans[st->ooo_count - 1u];
                    st->ooo_lens[i] = st->ooo_lens[st->ooo_count - 1u];
                    st->ooo_count--;
                    progressed = true;
                    break;
                }
            }
        }
    } else {
        // Out-of-order arrival -> record HoL stall
        st->hol_stall_us += (now_us & 0xfffu) + 50u;
        if (st->ooo_count < MP_MAX_REORDER) {
            st->ooo_spans[st->ooo_count] = off;
            st->ooo_lens[st->ooo_count] = len;
            st->ooo_count++;
        }
    }
}

static int find_free_inflight(const mp_conn_t *c) {
    for (int i = 0; i < MP_MAX_INFLIGHT; i++) {
        if (!c->inflight[i].used) return i;
    }
    return -1;
}

uint32_t mp_schedule_tick(mp_conn_t *c, uint64_t now_us, uint64_t *rng, uint32_t tick_idx) {
    // 1. Refill pacing tokens (1000 us tick)
    for (int i = 0; i < MP_NUM_PATHS; i++) {
        mp_refill_pacing(&c->paths[i], 1000.0f);
    }

    // 2. Process arriving ACKs and packet losses from in-flight ring
    uint32_t completed = 0;
    for (int i = 0; i < MP_MAX_INFLIGHT; i++) {
        mp_inflight_pkt_t *pkt = &c->inflight[i];
        if (!pkt->used) continue;

        if (pkt->will_drop && now_us >= pkt->sent_us + (uint64_t)(c->paths[pkt->path_id].srtt_us * 1.8f)) {
            mp_on_loss(&c->paths[pkt->path_id], pkt->len);
            // Rebalance / retransmit lost frame on the current fastest path
            path_pick_t repick = mp_pick_paths_simd(c->paths, c->streams[pkt->stream_id].priority, pkt->len);
            int target_p = (repick.best_path >= 0) ? repick.best_path : (int)pkt->path_id;
            if (target_p != (int)pkt->path_id) c->rebal_moves++;

            mp_path_t *np = &c->paths[target_p];
            uint64_t r = glorp_splitmix64(rng);
            float one_way = (np->srtt_us * 0.5f) + (float)((int32_t)(r & 0x3ffu) - 256);
            if (one_way < 1000.0f) one_way = 1000.0f;

            pkt->path_id = (uint32_t)target_p;
            pkt->pn = np->pn_next++;
            pkt->sent_us = now_us;
            pkt->arrive_us = now_us + (uint64_t)(one_way * 2.0f);
            pkt->will_drop = false;
            pkt->is_retrans = true;
            np->bytes_in_flight += pkt->len;
            np->pkt_sent++;
            if (np->pacing_tokens >= (int32_t)pkt->len) np->pacing_tokens -= (int32_t)pkt->len;
        } else if (!pkt->will_drop && now_us >= pkt->arrive_us) {
            float sample_rtt = (float)(now_us - pkt->sent_us);
            mp_on_ack(&c->paths[pkt->path_id], pkt->len, sample_rtt);
            rx_deliver_frame(c, pkt->stream_id, pkt->stream_off, pkt->len, now_us);
            c->streams[pkt->stream_id].acked_off += pkt->len;
            pkt->used = false;
            completed++;
        }
    }

    // 3. Replenish stream queues periodically so pipeline stays busy
    if ((tick_idx % 20u) == 0u) {
        for (uint32_t s = 0; s < MP_NUM_STREAMS; s++) {
            c->streams[s].queued_bytes += 4800u + (s * 1200u);
        }
    }

    // 4. Schedule new packets in strict stream priority order
    uint32_t scheduled = 0;
    for (uint8_t prio = 0; prio < 4; prio++) {
        for (uint32_t s = 0; s < MP_NUM_STREAMS; s++) {
            mp_stream_t *st = &c->streams[s];
            if (st->priority != prio || st->queued_bytes == 0u) continue;

            uint32_t burst = (prio == 0u) ? 2u : 3u;
            for (uint32_t b = 0; b < burst && st->queued_bytes > 0u; b++) {
                uint32_t flen = st->queued_bytes > 1200u ? 1200u : st->queued_bytes;
                path_pick_t pick = mp_pick_paths_simd(c->paths, prio, flen);
                if (pick.best_path < 0) break;

                int slot = find_free_inflight(c);
                if (slot < 0) break;

                mp_path_t *p = &c->paths[pick.best_path];
                uint64_t r = glorp_splitmix64(rng);

                // Path-specific physical latency & loss model
                float base_rtt = 11000.0f;
                uint32_t drop_mod = 128u;
                if (pick.best_path == 0) {
                    // Wi-Fi interference burst between ticks 400..650
                    base_rtt = (tick_idx >= 400u && tick_idx < 650u) ? 48000.0f : 10500.0f;
                    drop_mod = (tick_idx >= 400u && tick_idx < 650u) ? 16u : 96u;
                } else if (pick.best_path == 1) {
                    // 5G mmWave handover spike between ticks 900..1020
                    base_rtt = (tick_idx >= 900u && tick_idx < 1020u) ? 35000.0f : 14500.0f;
                    drop_mod = (tick_idx >= 900u && tick_idx < 1020u) ? 24u : 80u;
                } else if (pick.best_path == 2) {
                    base_rtt = 21500.0f;
                    drop_mod = 256u;
                } else {
                    base_rtt = 43000.0f;
                    drop_mod = 64u;
                }

                float jitter = (float)((int32_t)(r & 0x7ffu) - 512);
                float sim_rtt = base_rtt + jitter + (float)(p->bytes_in_flight / 64u);
                if (sim_rtt < 2000.0f) sim_rtt = 2000.0f;

                mp_inflight_pkt_t *npkt = &c->inflight[slot];
                npkt->used = true;
                npkt->is_retrans = false;
                npkt->path_id = (uint32_t)pick.best_path;
                npkt->pn = p->pn_next++;
                npkt->stream_id = s;
                npkt->stream_off = st->send_off;
                npkt->len = flen;
                npkt->sent_us = now_us;
                npkt->arrive_us = now_us + (uint64_t)sim_rtt;
                npkt->will_drop = ((r >> 16) % drop_mod) == 0u;

                p->bytes_in_flight += flen;
                p->pacing_tokens -= (int32_t)flen;
                p->pkt_sent++;

                // Priority 0 control stream duplicates onto backup path to eliminate tail latency
                if (prio == 0u && pick.backup_path >= 0 && flen <= 512u) {
                    int dup_slot = find_free_inflight(c);
                    if (dup_slot >= 0) {
                        mp_path_t *bp = &c->paths[pick.backup_path];
                        mp_inflight_pkt_t *dpkt = &c->inflight[dup_slot];
                        *dpkt = *npkt;
                        dpkt->path_id = (uint32_t)pick.backup_path;
                        dpkt->pn = bp->pn_next++;
                        dpkt->arrive_us = now_us + (uint64_t)(bp->srtt_us + 1500.0f);
                        dpkt->will_drop = false;
                        bp->bytes_in_flight += flen;
                        bp->pacing_tokens -= (int32_t)flen;
                        bp->pkt_sent++;
                        c->dup_sends++;
                    }
                }

                st->send_off += flen;
                st->queued_bytes -= flen;
                scheduled++;
            }
        }
    }

    if ((tick_idx % 64u) == 0u) {
        c->digest = XXH64(c->paths, sizeof(c->paths), c->digest ^ ((uint64_t)scheduled << 32) ^ completed);
    }
    return scheduled;
}
