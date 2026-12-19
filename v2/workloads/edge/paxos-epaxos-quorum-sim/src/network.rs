use core::cmp::Ordering;
use std::collections::BinaryHeap;

use rand_chacha::ChaCha8Rng;
use rand_core::RngCore;

use crate::types::{Ballot, Command, Deps, InstanceId, ReplicaId, Status};

#[derive(Clone, Debug)]
pub enum Message {
    ClientSubmit {
        cmd: Command,
    },
    PreAccept {
        from: ReplicaId,
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
        ballot: Ballot,
    },
    PreAcceptOk {
        from: ReplicaId,
        inst: InstanceId,
        seq: u32,
        deps: Deps,
        ballot: Ballot,
    },
    Accept {
        from: ReplicaId,
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
        ballot: Ballot,
    },
    AcceptOk {
        from: ReplicaId,
        inst: InstanceId,
        ballot: Ballot,
    },
    Commit {
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
    },
    Prepare {
        from: ReplicaId,
        inst: InstanceId,
        ballot: Ballot,
    },
    PrepareOk {
        from: ReplicaId,
        inst: InstanceId,
        ballot: Ballot,
        status: Status,
        cmd: Command,
        seq: u32,
        deps: Deps,
        accepted_ballot: Ballot,
        from_initial_leader: bool,
    },
    TryPreAccept {
        from: ReplicaId,
        inst: InstanceId,
        cmd: Command,
        seq: u32,
        deps: Deps,
        ballot: Ballot,
    },
    TryPreAcceptOk {
        inst: InstanceId,
        ballot: Ballot,
        ok: bool,
    },
    RecoveryCheck {
        inst: InstanceId,
    },
}

#[derive(Clone, Debug)]
pub struct NetEvent {
    pub deliver_tick: u64,
    pub order_seq: u64,
    pub to: ReplicaId,
    pub msg: Message,
}

impl PartialEq for NetEvent {
    fn eq(&self, other: &Self) -> bool {
        self.deliver_tick == other.deliver_tick && self.order_seq == other.order_seq
    }
}
impl Eq for NetEvent {}

impl PartialOrd for NetEvent {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl Ord for NetEvent {
    fn cmp(&self, other: &Self) -> Ordering {
        // Min-heap via reversed comparison
        other
            .deliver_tick
            .cmp(&self.deliver_tick)
            .then_with(|| other.order_seq.cmp(&self.order_seq))
    }
}

pub struct Network {
    pub num_replicas: usize,
    pub now: u64,
    next_seq: u64,
    queue: BinaryHeap<NetEvent>,
    base_latency: Vec<Vec<u64>>,
    pub crashed: Vec<bool>,
    pub msgs_sent: u64,
    pub msgs_dropped: u64,
}

impl Network {
    pub fn new(num_replicas: usize) -> Self {
        // Realistic geo-distributed one-way WAN latencies (ms)
        let mut base = vec![vec![15u64; num_replicas]; num_replicas];
        let coords: [(i64, i64); 7] = [
            (39, -77),  // us-east
            (37, -122), // us-west
            (53, -6),   // eu-west
            (19, 73),   // ap-south
            (35, 139),  // ap-northeast
            (50, 8),    // eu-central
            (-23, -46), // sa-east
        ];
        for i in 0..num_replicas {
            for j in 0..num_replicas {
                if i == j {
                    base[i][j] = 1;
                } else {
                    let (a1, b1) = coords[i % coords.len()];
                    let (a2, b2) = coords[j % coords.len()];
                    let dlat = (a1 - a2).unsigned_abs();
                    let dlon = (b1 - b2).unsigned_abs().min(360 - (b1 - b2).unsigned_abs());
                    base[i][j] = 10 + (dlat + dlon) / 2;
                }
            }
        }
        Self {
            num_replicas,
            now: 0,
            next_seq: 1,
            queue: BinaryHeap::new(),
            base_latency: base,
            crashed: vec![false; num_replicas],
            msgs_sent: 0,
            msgs_dropped: 0,
        }
    }

    pub fn nearest_peers(&self, from: ReplicaId) -> Vec<ReplicaId> {
        let mut peers: Vec<ReplicaId> = (0..self.num_replicas as ReplicaId)
            .filter(|&r| r != from)
            .collect();
        peers.sort_by_key(|&r| (self.base_latency[from as usize][r as usize], r));
        peers
    }

    pub fn send(&mut self, from: ReplicaId, to: ReplicaId, msg: Message, rng: &mut ChaCha8Rng) {
        self.msgs_sent += 1;
        if self.crashed[from as usize] || self.crashed[to as usize] {
            self.msgs_dropped += 1;
            return;
        }
        let base = self.base_latency[from as usize][to as usize];
        let jitter = (rng.next_u32() % 11) as u64;
        let deliver_tick = self.now + base + jitter;
        let order_seq = self.next_seq;
        self.next_seq += 1;
        self.queue.push(NetEvent {
            deliver_tick,
            order_seq,
            to,
            msg,
        });
    }

    pub fn schedule_at(&mut self, tick: u64, to: ReplicaId, msg: Message) {
        let order_seq = self.next_seq;
        self.next_seq += 1;
        self.queue.push(NetEvent {
            deliver_tick: tick,
            order_seq,
            to,
            msg,
        });
    }

    pub fn pop_next(&mut self) -> Option<NetEvent> {
        let ev = self.queue.pop()?;
        if ev.deliver_tick > self.now {
            self.now = ev.deliver_tick;
        }
        Some(ev)
    }

    pub fn is_empty(&self) -> bool {
        self.queue.is_empty()
    }
}
