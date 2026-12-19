use std::cmp::Reverse;
use std::collections::BinaryHeap;

use bytes::BytesMut;
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};
use xxhash_rust::xxh3::xxh3_64;

use crate::ack_frame::{AckFrame, AckRangeList, EcnCounts};
use crate::congestion::{CcAlgorithm, MAX_DATAGRAM_SIZE};
use crate::packet_space::PacketSpace;
use crate::recovery::{LossRecoveryEngine, TimerAction};

struct PathProfile {
    name_tag: u64,
    algo: CcAlgorithm,
    base_one_way_us: u64,
    jitter_us: u64,
    loss_ppm: u32,
    reorder_ppm: u32,
    ecn_ppm: u32,
    blackout_start_us: u64,
    blackout_end_us: u64,
    target_packets: u32,
}

#[derive(Eq, PartialEq)]
struct NetEvent {
    deliver_us: u64,
    seq_order: u64,
    kind: EventKind,
}

#[derive(Eq, PartialEq)]
enum EventKind {
    DataPacket {
        space_idx: u8,
        pn: u64,
        ecn_ce: bool,
    },
    AckWire {
        space_idx: u8,
        wire: Vec<u8>,
    },
}

impl Ord for NetEvent {
    fn cmp(&self, other: &Self) -> core::cmp::Ordering {
        self.deliver_us
            .cmp(&other.deliver_us)
            .then_with(|| self.seq_order.cmp(&other.seq_order))
    }
}

impl PartialOrd for NetEvent {
    fn partial_cmp(&self, other: &Self) -> Option<core::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

fn space_from_u8(v: u8) -> PacketSpace {
    match v {
        0 => PacketSpace::Initial,
        1 => PacketSpace::Handshake,
        _ => PacketSpace::ApplicationData,
    }
}

fn simulate_connection(profile: &PathProfile, rng: &mut ChaCha8Rng) -> u64 {
    let mut engine = LossRecoveryEngine::new(profile.algo, 0);
    let mut rx_acks = [
        AckRangeList::new(),
        AckRangeList::new(),
        AckRangeList::new(),
    ];
    let mut rx_ecn = [EcnCounts::default(); 3];
    let mut rx_unacked_count = [0u32; 3];
    let mut next_pn = [0u64; 3];
    let mut next_stream_seq = 1u32;
    let mut event_seq = 0u64;
    let mut queue: BinaryHeap<Reverse<NetEvent>> = BinaryHeap::new();
    let mut wire_digest = profile.name_tag;

    let mut now_us = 0u64;

    // Helper closure to transmit a packet over the simulated noisy path
    let send_one = |engine: &mut LossRecoveryEngine,
                    queue: &mut BinaryHeap<Reverse<NetEvent>>,
                    rng: &mut ChaCha8Rng,
                    next_pn: &mut [u64; 3],
                    event_seq: &mut u64,
                    space: PacketSpace,
                    send_ts: u64,
                    size_bytes: u32,
                    is_crypto: bool,
                    stream_seq: u32| {
        let sidx = space.index();
        let pn = next_pn[sidx];
        next_pn[sidx] += 1;

        engine.on_packet_sent(
            space,
            pn,
            send_ts,
            size_bytes,
            true,
            true,
            is_crypto,
            stream_seq,
        );

        let in_blackout =
            send_ts >= profile.blackout_start_us && send_ts < profile.blackout_end_us;
        let dropped = in_blackout || ((rng.next_u32() % 1_000_000) < profile.loss_ppm);
        if !dropped {
            let jitter = rng.next_u64() % (profile.jitter_us.max(1));
            let reorder_extra = if (rng.next_u32() % 1_000_000) < profile.reorder_ppm {
                profile.jitter_us * 3 + (rng.next_u64() % 12_000)
            } else {
                0
            };
            let ecn_ce = (rng.next_u32() % 1_000_000) < profile.ecn_ppm;
            let deliver = send_ts + profile.base_one_way_us + jitter + reorder_extra;
            *event_seq += 1;
            queue.push(Reverse(NetEvent {
                deliver_us: deliver,
                seq_order: *event_seq,
                kind: EventKind::DataPacket {
                    space_idx: sidx as u8,
                    pn,
                    ecn_ce,
                },
            }));
        }
    };

    // Phase 1: Initial flight (ClientHello CRYPTO packet)
    send_one(
        &mut engine,
        &mut queue,
        rng,
        &mut next_pn,
        &mut event_seq,
        PacketSpace::Initial,
        now_us,
        MAX_DATAGRAM_SIZE as u32,
        true,
        0,
    );

    let mut handshake_started = false;
    let mut app_packets_sent = 0u32;
    let max_sim_time_us = 30_000_000u64;
    let mut step_guard = 0u32;

    while now_us < max_sim_time_us && step_guard < 35_000 {
        step_guard += 1;

        // Advance simulation clock to the next network event or loss-detection timer
        let next_event_us = queue.peek().map(|e| e.0.deliver_us);
        let next_timer_us = engine.loss_detection_timer_us;

        let target_us = match (next_event_us, next_timer_us) {
            (Some(ev), Some(tm)) => ev.min(tm),
            (Some(ev), None) => ev,
            (None, Some(tm)) => tm,
            (None, None) => {
                if app_packets_sent >= profile.target_packets {
                    break;
                }
                now_us + 2_000
            }
        };
        now_us = now_us.max(target_us);

        // Drain all network events due at or before now_us
        while let Some(top) = queue.peek() {
            if top.0.deliver_us > now_us {
                break;
            }
            let ev = queue.pop().unwrap().0;
            match ev.kind {
                EventKind::DataPacket {
                    space_idx,
                    pn,
                    ecn_ce,
                } => {
                    let sidx = space_idx as usize;
                    rx_acks[sidx].insert(pn);
                    if ecn_ce {
                        rx_ecn[sidx].ecn_ce += 1;
                    } else {
                        rx_ecn[sidx].ect0 += 1;
                    }
                    rx_unacked_count[sidx] += 1;

                    // Immediate ACK for Initial/Handshake or every 2 AppData packets (delayed ACK)
                    let ack_thresh = if sidx < 2 { 1 } else { 2 };
                    if rx_unacked_count[sidx] >= ack_thresh {
                        rx_unacked_count[sidx] = 0;
                        let ack_delay_us = if sidx == 2 {
                            1_200 + (rng.next_u64() % 4_000)
                        } else {
                            200
                        };
                        let ack_delay_enc = ack_delay_us >> engine.ack_delay_exponent;
                        let mut wire = BytesMut::with_capacity(64);
                        let ecn_opt = if profile.ecn_ppm > 0 {
                            Some(rx_ecn[sidx])
                        } else {
                            None
                        };
                        if AckFrame::encode_from_list(
                            &rx_acks[sidx],
                            ack_delay_enc,
                            ecn_opt,
                            &mut wire,
                        ) {
                            let bytes = wire.to_vec();
                            wire_digest = wire_digest.rotate_left(5) ^ xxh3_64(&bytes);
                            let ret_jitter = rng.next_u64() % (profile.jitter_us.max(1));
                            let ack_deliver =
                                now_us + ack_delay_us + profile.base_one_way_us + ret_jitter;
                            event_seq += 1;
                            queue.push(Reverse(NetEvent {
                                deliver_us: ack_deliver,
                                seq_order: event_seq,
                                kind: EventKind::AckWire {
                                    space_idx,
                                    wire: bytes,
                                },
                            }));
                        }
                    }
                }
                EventKind::AckWire { space_idx, wire } => {
                    let space = space_from_u8(space_idx);
                    let ok = engine.on_ack_frame_wire(space, &wire, now_us);
                    assert!(ok);

                    // Handshake progression: Initial ACKed -> send Handshake flight & discard Initial
                    if space == PacketSpace::Initial && !handshake_started {
                        handshake_started = true;
                        engine.discard_space(PacketSpace::Initial, now_us);
                        for k in 0..3 {
                            send_one(
                                &mut engine,
                                &mut queue,
                                rng,
                                &mut next_pn,
                                &mut event_seq,
                                PacketSpace::Handshake,
                                now_us + k * 250,
                                MAX_DATAGRAM_SIZE as u32,
                                true,
                                0,
                            );
                        }
                    } else if space == PacketSpace::Handshake && !engine.handshake_confirmed {
                        if engine.spaces[PacketSpace::Handshake.index()].ack_eliciting_in_flight
                            == 0
                        {
                            engine.handshake_confirmed = true;
                            engine.discard_space(PacketSpace::Handshake, now_us);
                        }
                    }
                }
            }
        }

        // Fire RFC 9002 loss detection / PTO timer if expired
        if let Some(t) = engine.loss_detection_timer_us {
            if now_us >= t {
                match engine.on_loss_detection_timeout(now_us) {
                    TimerAction::PtoProbe { space, probe_count } => {
                        for p in 0..probe_count {
                            send_one(
                                &mut engine,
                                &mut queue,
                                rng,
                                &mut next_pn,
                                &mut event_seq,
                                space,
                                now_us + (p as u64) * 150,
                                MAX_DATAGRAM_SIZE as u32,
                                space != PacketSpace::ApplicationData,
                                0xffff_fffe,
                            );
                        }
                    }
                    TimerAction::LossTimeout(_) | TimerAction::None => {}
                }
            }
        }

        // Once handshake is confirmed, transmit ApplicationData & retransmissions subject to cwnd + pacing
        if engine.handshake_confirmed {
            let mut burst_sent = 0u32;
            while burst_sent < 8 {
                if let Some((r_space, r_seq, r_sz)) = engine.retransmit_queue.pop() {
                    if engine.spaces[r_space.index()].discarded {
                        continue;
                    }
                    if !engine.cc.can_send(r_sz as u64) {
                        engine.retransmit_queue.push((r_space, r_seq, r_sz));
                        break;
                    }
                    let send_ts = engine.pacer.schedule_send(
                        now_us,
                        r_sz as u64,
                        &engine.cc,
                        &engine.rtt,
                    );
                    send_one(
                        &mut engine,
                        &mut queue,
                        rng,
                        &mut next_pn,
                        &mut event_seq,
                        r_space,
                        send_ts,
                        r_sz,
                        false,
                        r_seq,
                    );
                    burst_sent += 1;
                    continue;
                }

                if app_packets_sent < profile.target_packets
                    && engine.cc.can_send(MAX_DATAGRAM_SIZE)
                {
                    let send_ts = engine.pacer.schedule_send(
                        now_us,
                        MAX_DATAGRAM_SIZE,
                        &engine.cc,
                        &engine.rtt,
                    );
                    let seq = next_stream_seq;
                    next_stream_seq += 1;
                    app_packets_sent += 1;
                    send_one(
                        &mut engine,
                        &mut queue,
                        rng,
                        &mut next_pn,
                        &mut event_seq,
                        PacketSpace::ApplicationData,
                        send_ts,
                        MAX_DATAGRAM_SIZE as u32,
                        false,
                        seq,
                    );
                    burst_sent += 1;
                } else {
                    break;
                }
            }
        }

        if engine.handshake_confirmed
            && app_packets_sent >= profile.target_packets
            && engine.retransmit_queue.is_empty()
            && engine.spaces[PacketSpace::ApplicationData.index()].ack_eliciting_in_flight == 0
            && queue.is_empty()
        {
            break;
        }
    }

    // Fold complete RFC 9002 recovery & CC telemetry into deterministic connection digest
    let summary: [u64; 14] = [
        wire_digest,
        engine.total_packets_sent,
        engine.total_packets_acked,
        engine.total_packets_lost,
        engine.total_pto_fires as u64,
        engine.total_loss_timer_fires as u64,
        engine.rtt.min_rtt_us,
        engine.rtt.smoothed_rtt_us,
        engine.rtt.rttvar_us,
        engine.cc.cwnd,
        engine.cc.ssthresh,
        engine.cc.congestion_events as u64,
        ((engine.cc.persistent_congestion_events as u64) << 32)
            | (engine.cc.ecn_ce_reactions as u64),
        engine.pacer.total_pacing_delay_us ^ ((engine.pacer.paced_delays_count as u64) << 24),
    ];

    let mut raw = [0u8; 14 * 8];
    for (i, &v) in summary.iter().enumerate() {
        raw[i * 8..(i + 1) * 8].copy_from_slice(&v.to_le_bytes());
    }
    xxh3_64(&raw)
}

pub fn run_quic_benchmark() -> u64 {
    let profiles = [
        PathProfile {
            name_tag: 0x5155_4943_0001_0001,
            algo: CcAlgorithm::NewReno,
            base_one_way_us: 12_000,
            jitter_us: 3_500,
            loss_ppm: 18_000,    // 1.8% random loss
            reorder_ppm: 65_000, // 6.5% reordering
            ecn_ppm: 0,
            blackout_start_us: u64::MAX,
            blackout_end_us: u64::MAX,
            target_packets: 950,
        },
        PathProfile {
            name_tag: 0x5155_4943_0002_0002,
            algo: CcAlgorithm::Cubic,
            base_one_way_us: 45_000,
            jitter_us: 8_000,
            loss_ppm: 12_000, // high-BDP transcontinental with CUBIC
            reorder_ppm: 25_000,
            ecn_ppm: 0,
            blackout_start_us: 1_200_000,
            blackout_end_us: 1_360_000, // 160ms tail-drop burst
            target_packets: 1100,
        },
        PathProfile {
            name_tag: 0x5155_4943_0003_0003,
            algo: CcAlgorithm::Cubic,
            base_one_way_us: 28_000,
            jitter_us: 14_000,
            loss_ppm: 22_000,
            reorder_ppm: 40_000,
            ecn_ppm: 0,
            blackout_start_us: 900_000,
            blackout_end_us: 1_850_000, // 950ms cellular handoff -> PTO backoff + persistent congestion
            target_packets: 850,
        },
        PathProfile {
            name_tag: 0x5155_4943_0004_0004,
            algo: CcAlgorithm::NewReno,
            base_one_way_us: 4_000,
            jitter_us: 1_200,
            loss_ppm: 3_000,
            reorder_ppm: 10_000,
            ecn_ppm: 35_000, // ECN-CE active queue management
            blackout_start_us: u64::MAX,
            blackout_end_us: u64::MAX,
            target_packets: 1050,
        },
    ];

    let mut rng = ChaCha8Rng::from_seed([
        0x90, 0x02, 0x90, 0x00, 0x41, 0x43, 0x4b, 0x5f, 0x50, 0x54, 0x4f, 0x5f, 0x43, 0x43, 0x5f,
        0x32, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee,
        0xff, 0x01,
    ]);

    let mut acc = 0xcbf2_9ce4_8422_2325u64;
    for p in &profiles {
        let h = simulate_connection(p, &mut rng);
        acc = acc.rotate_left(13) ^ h.wrapping_mul(0x9e37_79b9_7f4a_7c15);
    }
    acc
}
