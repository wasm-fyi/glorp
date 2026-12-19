use smallvec::SmallVec;

use crate::ack_frame::AckFrame;
use crate::congestion::{CcAlgorithm, CongestionController, Pacer};
use crate::packet_space::{PacketSpace, PacketStatus, SentPacket, SentPacketRing};
use crate::rtt::{RttEstimator, K_MAX_ACK_DELAY_US};

/// RFC 9002 §6.1.1 Packet reordering threshold.
pub const K_PACKET_THRESHOLD: u64 = 3;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TimerAction {
    None,
    LossTimeout(PacketSpace),
    PtoProbe { space: PacketSpace, probe_count: u8 },
}

/// Complete RFC 9002 Loss Detection, Recovery, and Congestion Control Engine.
pub struct LossRecoveryEngine {
    pub spaces: [SentPacketRing; 3],
    pub rtt: RttEstimator,
    pub cc: CongestionController,
    pub pacer: Pacer,
    pub handshake_confirmed: bool,
    pub peer_completed_address_validation: bool,
    pub pto_count: u32,
    pub loss_detection_timer_us: Option<u64>,
    pub ack_delay_exponent: u32,

    // Telemetry counters
    pub total_packets_sent: u64,
    pub total_packets_acked: u64,
    pub total_packets_lost: u64,
    pub total_pto_fires: u32,
    pub total_loss_timer_fires: u32,
    pub retransmit_queue: Vec<(PacketSpace, u32, u32)>, // (space, stream_seq, size_bytes)
}

impl LossRecoveryEngine {
    pub fn new(algo: CcAlgorithm, start_us: u64) -> Self {
        Self {
            spaces: [
                SentPacketRing::new(),
                SentPacketRing::new(),
                SentPacketRing::new(),
            ],
            rtt: RttEstimator::new(K_MAX_ACK_DELAY_US),
            cc: CongestionController::new(algo),
            pacer: Pacer::new(start_us),
            handshake_confirmed: false,
            peer_completed_address_validation: true,
            pto_count: 0,
            loss_detection_timer_us: None,
            ack_delay_exponent: 3, // RFC 9000 default: 2^3 = 8 us units
            total_packets_sent: 0,
            total_packets_acked: 0,
            total_packets_lost: 0,
            total_pto_fires: 0,
            total_loss_timer_fires: 0,
            retransmit_queue: Vec::new(),
        }
    }

    pub fn on_packet_sent(
        &mut self,
        space: PacketSpace,
        pn: u64,
        now_us: u64,
        size_bytes: u32,
        ack_eliciting: bool,
        in_flight: bool,
        is_crypto: bool,
        stream_seq: u32,
    ) {
        let pkt = SentPacket {
            pn,
            time_sent_us: now_us,
            size_bytes,
            ack_eliciting,
            in_flight,
            is_crypto,
            stream_seq,
            status: PacketStatus::InFlight,
        };
        self.spaces[space.index()].push(pkt);
        self.total_packets_sent += 1;
        if in_flight {
            self.cc.on_packet_sent(size_bytes as u64);
            self.set_loss_detection_timer(now_us);
        }
    }

    /// Process a wire-encoded RFC 9000 ACK / ACK_ECN frame for `space` at timestamp `now_us`.
    pub fn on_ack_frame_wire(&mut self, space: PacketSpace, wire: &[u8], now_us: u64) -> bool {
        let Ok(ack) = AckFrame::decode(wire) else {
            return false;
        };
        self.on_ack_received(space, &ack, now_us);
        true
    }

    /// RFC 9002 Appendix A.7 OnAckReceived(ack, pn_space).
    pub fn on_ack_received(&mut self, space: PacketSpace, ack: &AckFrame, now_us: u64) {
        let sidx = space.index();
        if self.spaces[sidx].discarded {
            return;
        }

        let prev_largest = self.spaces[sidx].largest_acked_pn;
        self.spaces[sidx].largest_acked_pn = Some(
            prev_largest
                .map(|p| p.max(ack.largest_acked))
                .unwrap_or(ack.largest_acked),
        );

        // Collect newly acknowledged packets across all ACK ranges
        let mut newly_acked: SmallVec<[SentPacket; 32]> = SmallVec::new();
        let mut includes_ack_eliciting = false;
        let mut largest_newly_acked_pkt: Option<SentPacket> = None;

        for &(lo, hi) in &ack.ranges {
            let mut pn = lo;
            while pn <= hi {
                if let Some(off) = self.spaces[sidx].find_offset_by_pn(pn) {
                    if let Some(pkt) = self.spaces[sidx].get_at_mut(off) {
                        if pkt.status == PacketStatus::InFlight {
                            pkt.status = PacketStatus::Acked;
                            let copy = *pkt;
                            if copy.in_flight {
                                self.spaces[sidx].bytes_in_flight = self.spaces[sidx]
                                    .bytes_in_flight
                                    .saturating_sub(copy.size_bytes as u64);
                                if copy.ack_eliciting {
                                    self.spaces[sidx].ack_eliciting_in_flight = self.spaces[sidx]
                                        .ack_eliciting_in_flight
                                        .saturating_sub(1);
                                    includes_ack_eliciting = true;
                                }
                            }
                            if copy.pn == ack.largest_acked {
                                largest_newly_acked_pkt = Some(copy);
                            }
                            newly_acked.push(copy);
                        }
                    }
                }
                if pn == u64::MAX {
                    break;
                }
                pn += 1;
            }
        }

        if newly_acked.is_empty() {
            return;
        }
        self.total_packets_acked += newly_acked.len() as u64;

        // RTT update if largest_acked is newly acknowledged and at least one packet was ack-eliciting
        if let Some(largest_pkt) = largest_newly_acked_pkt {
            if includes_ack_eliciting {
                let latest_rtt = now_us.saturating_sub(largest_pkt.time_sent_us).max(500);
                let ack_delay_us = if space == PacketSpace::ApplicationData {
                    ack.ack_delay_encoded << self.ack_delay_exponent
                } else {
                    0
                };
                self.rtt
                    .update_rtt(now_us, latest_rtt, ack_delay_us, self.handshake_confirmed);

                if space == PacketSpace::ApplicationData {
                    let largest_sent = self.spaces[sidx].largest_sent_pn.unwrap_or(largest_pkt.pn);
                    self.cc
                        .on_rtt_sample_hystart(largest_pkt.pn, latest_rtt, largest_sent);
                }
            }
        }

        // Process ECN-CE increases (RFC 9002 §7.1)
        if let Some(ecn) = ack.ecn {
            let prev_ce = self.spaces[sidx].last_ecn.ecn_ce;
            if ecn.ecn_ce > prev_ce {
                self.spaces[sidx].last_ecn = ecn;
                if let Some(largest_pkt) = largest_newly_acked_pkt {
                    self.cc
                        .on_congestion_event(now_us, largest_pkt.time_sent_us, true);
                }
            } else {
                self.spaces[sidx].last_ecn = ecn;
            }
        }

        // Notify CC of acknowledged in-flight bytes
        for pkt in &newly_acked {
            if pkt.in_flight {
                self.cc
                    .on_packet_acked(now_us, pkt.time_sent_us, pkt.size_bytes as u64, &self.rtt);
            }
        }

        // Detect and remove lost packets
        self.detect_and_remove_lost_packets(space, now_us);

        // Reset PTO backoff unless waiting on handshake confirmation
        if self.peer_completed_address_validation {
            self.pto_count = 0;
        }
        self.spaces[sidx].compact_head();
        self.set_loss_detection_timer(now_us);
    }

    /// RFC 9002 Appendix A.10 DetectAndRemoveLostPackets(pn_space).
    pub fn detect_and_remove_lost_packets(&mut self, space: PacketSpace, now_us: u64) {
        let sidx = space.index();
        let Some(largest_acked) = self.spaces[sidx].largest_acked_pn else {
            return;
        };

        self.spaces[sidx].loss_time_us = None;
        let loss_delay = self.rtt.loss_delay_us();
        let lost_send_time = now_us.saturating_sub(loss_delay);

        let mut lost_packets: SmallVec<[SentPacket; 32]> = SmallVec::new();
        let ring_len = self.spaces[sidx].len();

        for off in 0..ring_len {
            let Some(pkt) = self.spaces[sidx].get_at_mut(off) else {
                continue;
            };
            if pkt.status != PacketStatus::InFlight || pkt.pn > largest_acked {
                continue;
            }
            let by_time = pkt.time_sent_us <= lost_send_time;
            let by_pkt = largest_acked >= pkt.pn + K_PACKET_THRESHOLD;
            if by_time || by_pkt {
                pkt.status = PacketStatus::DeclaredLost;
                let copy = *pkt;
                if copy.in_flight {
                    self.spaces[sidx].bytes_in_flight = self.spaces[sidx]
                        .bytes_in_flight
                        .saturating_sub(copy.size_bytes as u64);
                    if copy.ack_eliciting {
                        self.spaces[sidx].ack_eliciting_in_flight = self.spaces[sidx]
                            .ack_eliciting_in_flight
                            .saturating_sub(1);
                    }
                }
                lost_packets.push(copy);
            } else {
                let candidate_loss_time = pkt.time_sent_us.saturating_add(loss_delay);
                self.spaces[sidx].loss_time_us = Some(
                    self.spaces[sidx]
                        .loss_time_us
                        .map(|t| t.min(candidate_loss_time))
                        .unwrap_or(candidate_loss_time),
                );
            }
        }

        if !lost_packets.is_empty() {
            self.total_packets_lost += lost_packets.len() as u64;
            let mut largest_lost_time = 0u64;
            for pkt in &lost_packets {
                if pkt.in_flight {
                    self.cc.on_bytes_removed(pkt.size_bytes as u64);
                    largest_lost_time = largest_lost_time.max(pkt.time_sent_us);
                }
                if pkt.ack_eliciting {
                    if pkt.is_crypto {
                        self.retransmit_queue
                            .insert(0, (space, pkt.stream_seq, pkt.size_bytes));
                    } else {
                        self.retransmit_queue
                            .push((space, pkt.stream_seq, pkt.size_bytes));
                    }
                }
            }
            if largest_lost_time > 0 {
                self.cc.on_congestion_event(now_us, largest_lost_time, false);
            }

            // RFC 9002 §7.6 Persistent Congestion check
            if self.in_persistent_congestion(&lost_packets) {
                self.cc.on_persistent_congestion();
            }
        }
    }

    fn in_persistent_congestion(&self, lost_packets: &[SentPacket]) -> bool {
        let Some(first_rtt_ts) = self.rtt.first_rtt_sample_us else {
            return false;
        };
        if lost_packets.len() < 2 {
            return false;
        }
        let pc_period = self.rtt.persistent_congestion_duration_us();
        let mut earliest: Option<u64> = None;
        let mut latest: u64 = 0;
        for p in lost_packets {
            if p.ack_eliciting && p.time_sent_us >= first_rtt_ts {
                earliest = Some(earliest.map(|e| e.min(p.time_sent_us)).unwrap_or(p.time_sent_us));
                latest = latest.max(p.time_sent_us);
            }
        }
        match earliest {
            Some(e) => latest.saturating_sub(e) >= pc_period,
            None => false,
        }
    }

    fn earliest_loss_time(&self) -> Option<(u64, PacketSpace)> {
        let mut best: Option<(u64, PacketSpace)> = None;
        for space in PacketSpace::ALL {
            let s = &self.spaces[space.index()];
            if s.discarded {
                continue;
            }
            if let Some(t) = s.loss_time_us {
                if best.map_or(true, |(bt, _)| t < bt) {
                    best = Some((t, space));
                }
            }
        }
        best
    }

    fn pto_time_and_space(&self) -> Option<(u64, PacketSpace)> {
        let mut best: Option<(u64, PacketSpace)> = None;
        for space in PacketSpace::ALL {
            let s = &self.spaces[space.index()];
            if s.discarded || s.ack_eliciting_in_flight == 0 {
                continue;
            }
            if space == PacketSpace::ApplicationData && !self.handshake_confirmed {
                continue;
            }
            let include_delay = space == PacketSpace::ApplicationData;
            let dur = self.rtt.pto_with_backoff_us(include_delay, self.pto_count);
            let t = s.time_of_last_ack_eliciting_us.saturating_add(dur);
            if best.map_or(true, |(bt, _)| t < bt) {
                best = Some((t, space));
            }
        }
        best
    }

    /// RFC 9002 Appendix A.8 SetLossDetectionTimer().
    pub fn set_loss_detection_timer(&mut self, _now_us: u64) {
        if let Some((earliest_loss, _)) = self.earliest_loss_time() {
            self.loss_detection_timer_us = Some(earliest_loss);
            return;
        }
        let any_ack_eliciting = self
            .spaces
            .iter()
            .any(|s| !s.discarded && s.ack_eliciting_in_flight > 0);
        if !any_ack_eliciting && self.peer_completed_address_validation {
            self.loss_detection_timer_us = None;
            return;
        }
        if let Some((pto_time, _)) = self.pto_time_and_space() {
            self.loss_detection_timer_us = Some(pto_time);
        } else {
            self.loss_detection_timer_us = None;
        }
    }

    /// RFC 9002 Appendix A.9 OnLossDetectionTimeout().
    pub fn on_loss_detection_timeout(&mut self, now_us: u64) -> TimerAction {
        if let Some((loss_t, space)) = self.earliest_loss_time() {
            if now_us >= loss_t {
                self.total_loss_timer_fires += 1;
                self.detect_and_remove_lost_packets(space, now_us);
                self.spaces[space.index()].compact_head();
                self.set_loss_detection_timer(now_us);
                return TimerAction::LossTimeout(space);
            }
        }

        if let Some((pto_t, space)) = self.pto_time_and_space() {
            if now_us >= pto_t {
                self.pto_count += 1;
                self.total_pto_fires += 1;
                self.set_loss_detection_timer(now_us);
                return TimerAction::PtoProbe {
                    space,
                    probe_count: 2,
                };
            }
        }
        TimerAction::None
    }

    /// RFC 9002 §6.2.2 Discard Initial or Handshake packet number space upon key upgrade.
    pub fn discard_space(&mut self, space: PacketSpace, now_us: u64) {
        let removed = self.spaces[space.index()].discard();
        self.cc.on_bytes_removed(removed);
        self.set_loss_detection_timer(now_us);
    }
}
