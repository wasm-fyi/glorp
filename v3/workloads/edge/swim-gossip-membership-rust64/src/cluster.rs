use alloc::collections::BinaryHeap;
use alloc::vec::Vec;
use core::cmp::Reverse;
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

use crate::node::SwimNode;
use crate::protocol::{MemberStatus, NodeFlags, SwimPacket};

#[derive(Clone, Debug)]
struct NetEvent {
    deliver_tick: u64,
    seq_id: u64,
    packet: SwimPacket,
}

impl Ord for NetEvent {
    fn cmp(&self, other: &Self) -> core::cmp::Ordering {
        self.deliver_tick
            .cmp(&other.deliver_tick)
            .then_with(|| self.seq_id.cmp(&other.seq_id))
    }
}

impl PartialOrd for NetEvent {
    fn partial_cmp(&self, other: &Self) -> Option<core::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

impl PartialEq for NetEvent {
    fn eq(&self, other: &Self) -> bool {
        self.deliver_tick == other.deliver_tick && self.seq_id == other.seq_id
    }
}

impl Eq for NetEvent {}

pub struct SwimCluster {
    pub nodes: Vec<SwimNode>,
    pub rng: ChaCha8Rng,
    net_queue: BinaryHeap<Reverse<NetEvent>>,
    net_seq: u64,
    tx_scratch: Vec<SwimPacket>,
    pub drop_rate_pct: u32,
    pub packets_sent: u64,
    pub packets_dropped: u64,
}

impl SwimCluster {
    pub fn new(num_nodes: usize, seed: u64) -> Self {
        let mut nodes = Vec::with_capacity(num_nodes);
        for i in 0..num_nodes {
            let mut flags = NodeFlags::empty();
            if i < 3 {
                flags |= NodeFlags::SEED;
            }
            match i % 3 {
                0 => flags |= NodeFlags::GATEWAY,
                1 => flags |= NodeFlags::COMPUTE,
                _ => flags |= NodeFlags::STORAGE,
            }
            nodes.push(SwimNode::new(i as u16, num_nodes, flags, (i as u64) % 10));
        }
        Self {
            nodes,
            rng: ChaCha8Rng::seed_from_u64(seed),
            net_queue: BinaryHeap::with_capacity(256),
            net_seq: 0,
            tx_scratch: Vec::with_capacity(64),
            drop_rate_pct: 0,
            packets_sent: 0,
            packets_dropped: 0,
        }
    }

    fn flush_tx_scratch(&mut self, now_tick: u64) {
        for pkt in self.tx_scratch.drain(..) {
            self.packets_sent += 1;
            let src = &self.nodes[pkt.src as usize];
            let dst = &self.nodes[pkt.dst as usize];

            // Enforce network partition isolation (unless partition_group == 0)
            if src.partition_group != dst.partition_group {
                self.packets_dropped += 1;
                continue;
            }
            // Enforce deterministic link packet drop rate
            if self.drop_rate_pct > 0 && (self.rng.next_u32() % 100) < self.drop_rate_pct {
                self.packets_dropped += 1;
                continue;
            }

            let latency = 1 + (self.rng.next_u32() % 3) as u64;
            self.net_seq += 1;
            self.net_queue.push(Reverse(NetEvent {
                deliver_tick: now_tick + latency,
                seq_id: self.net_seq,
                packet: pkt,
            }));
        }
    }

    pub fn step_tick(&mut self, now_tick: u64) {
        // 1. Deliver all packets scheduled up to `now_tick`
        while let Some(Reverse(top)) = self.net_queue.peek() {
            if top.deliver_tick > now_tick {
                break;
            }
            let ev = self.net_queue.pop().unwrap().0;
            let dst_id = ev.packet.dst as usize;
            if dst_id < self.nodes.len() {
                self.nodes[dst_id].on_packet(&ev.packet, now_tick, &mut self.tx_scratch);
                if !self.tx_scratch.is_empty() {
                    self.flush_tx_scratch(now_tick);
                }
            }
        }

        // 2. Advance every node's SWIM state machine (timers, indirect ping-reqs, periodic pings)
        for i in 0..self.nodes.len() {
            self.nodes[i].on_tick(now_tick, &mut self.rng, &mut self.tx_scratch);
            if !self.tx_scratch.is_empty() {
                self.flush_tx_scratch(now_tick);
            }
        }
    }

    pub fn run_full_simulation(&mut self) {
        // Phase 1 (0..250): Clean steady state convergence
        self.drop_rate_pct = 0;
        for t in 0..250 {
            self.step_tick(t);
        }

        // Phase 2 (250..550): Lossy network (4% packet drop) triggering indirect PingReq + self-refutation
        self.drop_rate_pct = 4;
        for t in 250..550 {
            self.step_tick(t);
        }

        // Phase 3 (550..950): Abruptly crash 8 nodes (indices 5, 11, 17, 23, 29, 35, 41, 47)
        self.drop_rate_pct = 2;
        let crashed_ids = [5usize, 11, 17, 23, 29, 35, 41, 47];
        for &cid in &crashed_ids {
            self.nodes[cid].crashed = true;
            self.nodes[cid].flags |= NodeFlags::CRASHED;
        }
        for t in 550..950 {
            self.step_tick(t);
        }

        // Phase 4 (950..1300): Network partition isolating nodes 54..63 into partition_group 1
        for i in 54..self.nodes.len() {
            self.nodes[i].partition_group = 1;
            self.nodes[i].flags |= NodeFlags::PARTITIONED;
        }
        for t in 950..1300 {
            self.step_tick(t);
        }

        // Phase 5 (1300..1750): Heal partition & bring 4 crashed nodes back online with bumped incarnation
        for i in 54..self.nodes.len() {
            self.nodes[i].partition_group = 0;
            self.nodes[i].flags.remove(NodeFlags::PARTITIONED);
            self.nodes[i].rejoin(1300);
        }
        for &cid in &crashed_ids[..4] {
            self.nodes[cid].flags.remove(NodeFlags::CRASHED);
            self.nodes[cid].rejoin(1305);
        }
        self.drop_rate_pct = 0;
        for t in 1300..1750 {
            self.step_tick(t);
        }
    }

    pub fn count_status_from_seed(&self, status: MemberStatus) -> usize {
        self.nodes[0]
            .members
            .iter()
            .filter(|m| m.status == status)
            .count()
    }
}
