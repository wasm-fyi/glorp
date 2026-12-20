use alloc::collections::BinaryHeap;
use alloc::vec::Vec;
use core::cmp::Reverse;
use rand_chacha::ChaCha8Rng;
use rand_core::RngCore;

use crate::gossip::{apply_member_update, GossipBuffer};
use crate::protocol::{
    GossipUpdate, MemberEntry, MemberStatus, NodeFlags, NodeStats, PacketKind, SuspectTimer,
    SwimPacket, BASE_SUSPECT_TIMEOUT, DIRECT_PING_TIMEOUT, INDIRECT_K, INDIRECT_PING_TIMEOUT,
    PROBE_INTERVAL_TICKS,
};

#[derive(Copy, Clone, Debug)]
pub enum ProbePhase {
    WaitingDirect {
        target: u16,
        seq: u32,
        direct_deadline: u64,
    },
    WaitingIndirect {
        target: u16,
        seq: u32,
        indirect_deadline: u64,
    },
}

#[derive(Clone, Debug)]
pub struct SwimNode {
    pub id: u16,
    pub incarnation: u32,
    pub flags: NodeFlags,
    pub crashed: bool,
    pub partition_group: u8,
    pub lhm: u8,
    pub next_probe_tick: u64,
    pub next_seq: u32,
    pub members: Vec<MemberEntry>,
    pub probe_order: Vec<u16>,
    pub probe_cursor: usize,
    pub pending_probe: Option<ProbePhase>,
    pub suspicion_heap: BinaryHeap<Reverse<SuspectTimer>>,
    pub gossip: GossipBuffer,
    pub stats: NodeStats,
}

impl SwimNode {
    pub fn new(id: u16, total_nodes: usize, flags: NodeFlags, start_offset: u64) -> Self {
        let mut members = Vec::with_capacity(total_nodes);
        let mut probe_order = Vec::with_capacity(total_nodes.saturating_sub(1));
        for m in 0..total_nodes {
            let mid = m as u16;
            members.push(MemberEntry {
                id: mid,
                incarnation: 1,
                status: MemberStatus::Alive,
                flags,
                last_change_tick: 0,
            });
            if mid != id {
                probe_order.push(mid);
            }
        }
        Self {
            id,
            incarnation: 1,
            flags,
            crashed: false,
            partition_group: 0,
            lhm: 0,
            next_probe_tick: start_offset,
            next_seq: 1,
            members,
            probe_order,
            probe_cursor: 0,
            pending_probe: None,
            suspicion_heap: BinaryHeap::new(),
            gossip: GossipBuffer::new(total_nodes),
            stats: NodeStats::default(),
        }
    }

    fn shuffle_probe_order(&mut self, rng: &mut ChaCha8Rng) {
        let n = self.probe_order.len();
        for i in (1..n).rev() {
            let j = (rng.next_u32() as usize) % (i + 1);
            self.probe_order.swap(i, j);
        }
        self.probe_cursor = 0;
    }

    fn next_probe_target(&mut self, rng: &mut ChaCha8Rng) -> Option<u16> {
        let n = self.probe_order.len();
        for _ in 0..n {
            if self.probe_cursor >= n {
                self.shuffle_probe_order(rng);
            }
            let cand = self.probe_order[self.probe_cursor];
            self.probe_cursor += 1;
            if self.members[cand as usize].status != MemberStatus::Dead {
                return Some(cand);
            }
        }
        None
    }

    fn select_indirect_peers(&self, target: u16, rng: &mut ChaCha8Rng) -> [Option<u16>; INDIRECT_K] {
        let mut chosen = [None; INDIRECT_K];
        let n = self.members.len();
        if n <= 2 {
            return chosen;
        }
        let mut found = 0;
        let start = (rng.next_u32() as usize) % n;
        for off in 0..n {
            let cand = ((start + off) % n) as u16;
            if cand == self.id || cand == target {
                continue;
            }
            if self.members[cand as usize].status == MemberStatus::Alive {
                chosen[found] = Some(cand);
                found += 1;
                if found == INDIRECT_K {
                    break;
                }
            }
        }
        chosen
    }

    #[inline]
    fn suspicion_timeout(&self) -> u64 {
        BASE_SUSPECT_TIMEOUT + (self.lhm as u64) * 4
    }

    pub fn mark_suspect(&mut self, subject: u16, inc: u32, now_tick: u64, emit_gossip: bool) {
        let timeout = self.suspicion_timeout();
        let entry_flags = {
            let entry = &mut self.members[subject as usize];
            if entry.status == MemberStatus::Dead {
                return;
            }
            if inc > entry.incarnation || (inc == entry.incarnation && entry.status == MemberStatus::Alive) {
                entry.incarnation = inc;
                entry.status = MemberStatus::Suspect;
                entry.last_change_tick = now_tick;
                entry.flags
            } else {
                return;
            }
        };

        self.stats.suspect_marked += 1;
        let deadline = now_tick + timeout;
        self.suspicion_heap.push(Reverse(SuspectTimer {
            deadline_tick: deadline,
            subject,
            incarnation: inc,
        }));

        if emit_gossip {
            self.gossip.push_update(GossipUpdate {
                subject,
                incarnation: inc,
                status: MemberStatus::Suspect,
                flags: entry_flags,
                source: self.id,
            });
        }
    }

    pub fn refute_self(&mut self, observed_inc: u32, now_tick: u64) {
        let new_inc = self.incarnation.max(observed_inc) + 1;
        self.incarnation = new_inc;
        let me = &mut self.members[self.id as usize];
        me.incarnation = new_inc;
        me.status = MemberStatus::Alive;
        me.last_change_tick = now_tick;
        self.lhm = self.lhm.saturating_add(1).min(8);
        self.stats.refutations += 1;
        self.gossip.push_update(GossipUpdate {
            subject: self.id,
            incarnation: new_inc,
            status: MemberStatus::Alive,
            flags: self.flags,
            source: self.id,
        });
    }

    pub fn rejoin(&mut self, now_tick: u64) {
        self.crashed = false;
        self.incarnation += 1;
        let inc = self.incarnation;
        let me = &mut self.members[self.id as usize];
        me.incarnation = inc;
        me.status = MemberStatus::Alive;
        me.last_change_tick = now_tick;
        self.pending_probe = None;
        self.next_probe_tick = now_tick + 2;
        self.gossip.push_update(GossipUpdate {
            subject: self.id,
            incarnation: inc,
            status: MemberStatus::Alive,
            flags: self.flags,
            source: self.id,
        });
    }

    pub fn process_gossip(&mut self, updates: &[GossipUpdate], now_tick: u64) {
        for upd in updates {
            self.stats.gossip_rx += 1;
            let idx = upd.subject as usize;
            if idx >= self.members.len() {
                continue;
            }
            let is_self = upd.subject == self.id;
            let res = apply_member_update(&mut self.members[idx], upd, now_tick, is_self);
            match res {
                None => {
                    self.refute_self(upd.incarnation, now_tick);
                }
                Some(true) => {
                    if upd.status == MemberStatus::Suspect {
                        self.stats.suspect_marked += 1;
                        let deadline = now_tick + self.suspicion_timeout();
                        self.suspicion_heap.push(Reverse(SuspectTimer {
                            deadline_tick: deadline,
                            subject: upd.subject,
                            incarnation: upd.incarnation,
                        }));
                    } else if upd.status == MemberStatus::Dead {
                        self.stats.dead_marked += 1;
                    }
                    self.gossip.push_update(*upd);
                }
                Some(false) => {}
            }
        }
    }

    pub fn on_tick(
        &mut self,
        now_tick: u64,
        rng: &mut ChaCha8Rng,
        out_packets: &mut Vec<SwimPacket>,
    ) {
        if self.crashed {
            return;
        }

        // 1. Drain expired suspicion timers from min-heap (lazy deletion if refuted/superseded).
        while let Some(&Reverse(top)) = self.suspicion_heap.peek() {
            if top.deadline_tick > now_tick {
                break;
            }
            self.suspicion_heap.pop();
            let entry = &mut self.members[top.subject as usize];
            if entry.status == MemberStatus::Suspect && entry.incarnation == top.incarnation {
                entry.status = MemberStatus::Dead;
                entry.last_change_tick = now_tick;
                self.stats.dead_marked += 1;
                self.gossip.push_update(GossipUpdate {
                    subject: top.subject,
                    incarnation: top.incarnation,
                    status: MemberStatus::Dead,
                    flags: entry.flags,
                    source: self.id,
                });
            }
        }

        // 2. Check active probe timeouts (Direct -> Indirect PingReq -> Suspect).
        if let Some(phase) = self.pending_probe {
            match phase {
                ProbePhase::WaitingDirect {
                    target,
                    seq,
                    direct_deadline,
                } => {
                    if now_tick >= direct_deadline {
                        // Escalate to K indirect ping-req probes.
                        self.lhm = self.lhm.saturating_add(1).min(8);
                        let peers = self.select_indirect_peers(target, rng);
                        let mut sent_any = false;
                        for peer_opt in peers {
                            if let Some(peer) = peer_opt {
                                let gossip = self.gossip.pop_piggyback();
                                self.stats.gossip_tx += gossip.len() as u32;
                                self.stats.ping_reqs_sent += 1;
                                out_packets.push(SwimPacket {
                                    src: self.id,
                                    dst: peer,
                                    kind: PacketKind::PingReq {
                                        seq,
                                        target,
                                        requester: self.id,
                                    },
                                    gossip,
                                });
                                sent_any = true;
                            }
                        }
                        if sent_any {
                            self.pending_probe = Some(ProbePhase::WaitingIndirect {
                                target,
                                seq,
                                indirect_deadline: now_tick + INDIRECT_PING_TIMEOUT,
                            });
                        } else {
                            let inc = self.members[target as usize].incarnation;
                            self.mark_suspect(target, inc, now_tick, true);
                            self.pending_probe = None;
                        }
                    }
                }
                ProbePhase::WaitingIndirect {
                    target,
                    seq: _,
                    indirect_deadline,
                } => {
                    if now_tick >= indirect_deadline {
                        let inc = self.members[target as usize].incarnation;
                        self.mark_suspect(target, inc, now_tick, true);
                        self.pending_probe = None;
                    }
                }
            }
        }

        // 3. Initiate new periodic direct Ping if protocol period elapsed.
        if self.pending_probe.is_none() && now_tick >= self.next_probe_tick {
            let period = PROBE_INTERVAL_TICKS + (self.lhm as u64) * 2;
            self.next_probe_tick = now_tick + period;

            if let Some(target) = self.next_probe_target(rng) {
                let seq = self.next_seq;
                self.next_seq += 1;
                let gossip = self.gossip.pop_piggyback();
                self.stats.gossip_tx += gossip.len() as u32;
                self.stats.pings_sent += 1;
                out_packets.push(SwimPacket {
                    src: self.id,
                    dst: target,
                    kind: PacketKind::Ping { seq },
                    gossip,
                });
                self.pending_probe = Some(ProbePhase::WaitingDirect {
                    target,
                    seq,
                    direct_deadline: now_tick + DIRECT_PING_TIMEOUT,
                });
            }
        }
    }

    pub fn on_packet(
        &mut self,
        pkt: &SwimPacket,
        now_tick: u64,
        out_packets: &mut Vec<SwimPacket>,
    ) {
        if self.crashed {
            return;
        }

        self.process_gossip(&pkt.gossip, now_tick);

        match pkt.kind {
            PacketKind::Ping { seq } => {
                let gossip = self.gossip.pop_piggyback();
                self.stats.gossip_tx += gossip.len() as u32;
                out_packets.push(SwimPacket {
                    src: self.id,
                    dst: pkt.src,
                    kind: PacketKind::Ack { seq },
                    gossip,
                });
            }
            PacketKind::Ack { seq } => {
                if let Some(phase) = self.pending_probe {
                    let matched = match phase {
                        ProbePhase::WaitingDirect { target, seq: pseq, .. }
                        | ProbePhase::WaitingIndirect { target, seq: pseq, .. } => {
                            target == pkt.src && pseq == seq
                        }
                    };
                    if matched {
                        self.stats.acks_recv += 1;
                        self.lhm = self.lhm.saturating_sub(1);
                        self.pending_probe = None;
                        // Ensure direct responder is Alive if currently Suspect at same incarnation
                        let e = &mut self.members[pkt.src as usize];
                        if e.status == MemberStatus::Suspect {
                            e.incarnation += 1;
                            e.status = MemberStatus::Alive;
                            e.last_change_tick = now_tick;
                        }
                    }
                }
            }
            PacketKind::PingReq {
                seq,
                target,
                requester,
            } => {
                // Relay probe toward target on behalf of requester.
                let gossip = self.gossip.pop_piggyback();
                self.stats.gossip_tx += gossip.len() as u32;
                self.stats.pings_sent += 1;
                out_packets.push(SwimPacket {
                    src: self.id,
                    dst: target,
                    kind: PacketKind::IndirectAck {
                        seq,
                        target: self.id,
                        requester,
                    },
                    gossip,
                });
            }
            PacketKind::IndirectAck {
                seq,
                target,
                requester,
            } => {
                if requester == self.id {
                    // This is the indirect ack returning to the original requester!
                    if let Some(ProbePhase::WaitingIndirect {
                        target: ptarget,
                        seq: pseq,
                        ..
                    }) = self.pending_probe
                    {
                        if ptarget == target && pseq == seq {
                            self.stats.indirect_acks_recv += 1;
                            self.lhm = self.lhm.saturating_sub(1);
                            self.pending_probe = None;
                        }
                    }
                } else {
                    // Target received relay PingReq from proxy `target`; respond back to proxy or requester.
                    let gossip = self.gossip.pop_piggyback();
                    self.stats.gossip_tx += gossip.len() as u32;
                    out_packets.push(SwimPacket {
                        src: self.id,
                        dst: target,
                        kind: PacketKind::Nack {
                            seq,
                            target: self.id,
                            requester,
                        },
                        gossip,
                    });
                }
            }
            PacketKind::Nack {
                seq,
                target,
                requester,
            } => {
                // Proxy forwards target's alive ack back to original requester.
                let gossip = self.gossip.pop_piggyback();
                self.stats.gossip_tx += gossip.len() as u32;
                out_packets.push(SwimPacket {
                    src: self.id,
                    dst: requester,
                    kind: PacketKind::IndirectAck {
                        seq,
                        target,
                        requester,
                    },
                    gossip,
                });
            }
        }
    }
}
