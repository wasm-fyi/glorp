use rustc_hash::FxHashMap;
use smallvec::SmallVec;

use crate::acceptor::{Phase1bReply, Phase2bReply};
use crate::ballot::{AcceptedEntry, Ballot, CommandValue, NUM_NODES, PIPELINE_DEPTH, QUORUM_SIZE};

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum ProposerPhase {
    Idle,
    Preparing,
    Leading,
}

pub struct InFlightSlot {
    pub value: CommandValue,
    pub val_crc: u32,
    pub ack_mask: u8,
    pub committed: bool,
}

pub struct Proposer {
    pub node_id: u16,
    pub phase: ProposerPhase,
    pub ballot: Ballot,
    pub promise_mask: u8,
    pub recovered_slots: FxHashMap<u64, (Ballot, CommandValue)>,
    pub max_recovered_slot: u64,
    pub next_slot: u64,
    pub min_uncommitted_slot: u64,
    pub inflight: FxHashMap<u64, InFlightSlot>,
    pub pending_clients: SmallVec<[CommandValue; 64]>,
    pub holes_filled: u32,
    pub phase1_runs: u32,
    pub preempted_count: u32,
    pub commits_emitted: u32,
}

impl Proposer {
    pub fn new(node_id: u16) -> Self {
        Self {
            node_id,
            phase: ProposerPhase::Idle,
            ballot: Ballot { round: 0, node_id },
            promise_mask: 0,
            recovered_slots: FxHashMap::default(),
            max_recovered_slot: 0,
            next_slot: 1,
            min_uncommitted_slot: 1,
            inflight: FxHashMap::default(),
            pending_clients: SmallVec::new(),
            holes_filled: 0,
            phase1_runs: 0,
            preempted_count: 0,
            commits_emitted: 0,
        }
    }

    pub fn start_prepare(&mut self, min_round: u32, from_slot: u64) -> Ballot {
        let next_round = self.ballot.round.max(min_round) + 1;
        self.ballot = Ballot {
            round: next_round,
            node_id: self.node_id,
        };
        self.phase = ProposerPhase::Preparing;
        self.promise_mask = 0;
        self.recovered_slots.clear();
        self.max_recovered_slot = 0;
        self.min_uncommitted_slot = from_slot.max(self.min_uncommitted_slot);
        self.inflight.clear();
        self.phase1_runs += 1;
        self.ballot
    }

    pub fn enqueue_client(&mut self, cmd: CommandValue) {
        self.pending_clients.push(cmd);
    }

    /// Processes a Phase-1b reply; returns newly ready Phase-2a (slot, value) proposals
    /// once a quorum of promises is collected (including Phase-1b recovery and Noop hole filling).
    pub fn on_phase1b(
        &mut self,
        reply: Phase1bReply,
    ) -> SmallVec<[(u64, CommandValue); 16]> {
        let mut proposals = SmallVec::new();
        if self.phase != ProposerPhase::Preparing {
            return proposals;
        }
        match reply {
            Phase1bReply::Nack {
                promised,
                attempted,
                ..
            } => {
                if attempted == self.ballot {
                    self.preempted_count += 1;
                    self.phase = ProposerPhase::Idle;
                    self.ballot.round = self.ballot.round.max(promised.round);
                }
            }
            Phase1bReply::Promise {
                from,
                ballot,
                accepted,
                committed_watermark,
            } => {
                if ballot != self.ballot {
                    return proposals;
                }
                self.promise_mask |= 1u8 << from;
                if committed_watermark + 1 > self.min_uncommitted_slot {
                    self.min_uncommitted_slot = committed_watermark + 1;
                }

                for entry in accepted {
                    self.merge_recovered(entry);
                }

                if self.promise_mask.count_ones() as usize >= QUORUM_SIZE {
                    self.phase = ProposerPhase::Leading;
                    let start = self.min_uncommitted_slot;
                    let end = self.max_recovered_slot;

                    if end >= start {
                        for s in start..=end {
                            let val = if let Some((_, v)) = self.recovered_slots.get(&s) {
                                *v
                            } else {
                                // Hole detected in recovered Phase-1b log -> fill with Noop!
                                self.holes_filled += 1;
                                CommandValue::NOOP
                            };
                            self.register_inflight(s, val);
                            proposals.push((s, val));
                        }
                        self.next_slot = end + 1;
                    } else {
                        self.next_slot = start;
                    }
                    self.drain_client_pipeline(&mut proposals);
                }
            }
        }
        proposals
    }

    fn merge_recovered(&mut self, entry: AcceptedEntry) {
        if entry.slot > self.max_recovered_slot {
            self.max_recovered_slot = entry.slot;
        }
        match self.recovered_slots.get_mut(&entry.slot) {
            Some((b, v)) => {
                if entry.ballot > *b {
                    *b = entry.ballot;
                    *v = entry.value;
                }
            }
            None => {
                self.recovered_slots
                    .insert(entry.slot, (entry.ballot, entry.value));
            }
        }
    }

    fn register_inflight(&mut self, slot: u64, val: CommandValue) {
        let crc = val.crc32();
        self.inflight.insert(
            slot,
            InFlightSlot {
                value: val,
                val_crc: crc,
                ack_mask: 0,
                committed: false,
            },
        );
    }

    pub fn drain_client_pipeline(
        &mut self,
        out: &mut SmallVec<[(u64, CommandValue); 16]>,
    ) {
        if self.phase != ProposerPhase::Leading {
            return;
        }
        while !self.pending_clients.is_empty() && self.inflight.len() < PIPELINE_DEPTH {
            let cmd = self.pending_clients.remove(0);
            let s = self.next_slot;
            self.next_slot += 1;
            self.register_inflight(s, cmd);
            out.push((s, cmd));
        }
    }

    /// Processes a Phase-2b reply; returns `Some((slot, value))` if the slot just reached quorum commit.
    pub fn on_phase2b(
        &mut self,
        reply: Phase2bReply,
    ) -> Option<(u64, CommandValue)> {
        if self.phase != ProposerPhase::Leading {
            return None;
        }
        match reply {
            Phase2bReply::Nack {
                promised,
                attempted,
                ..
            } => {
                if attempted == self.ballot {
                    self.preempted_count += 1;
                    self.phase = ProposerPhase::Idle;
                    self.ballot.round = self.ballot.round.max(promised.round);
                }
                None
            }
            Phase2bReply::Accepted {
                from,
                ballot,
                slot,
                val_crc,
            } => {
                if ballot != self.ballot || from >= NUM_NODES {
                    return None;
                }
                let entry = self.inflight.get_mut(&slot)?;
                if entry.val_crc != val_crc {
                    return None;
                }
                entry.ack_mask |= 1u8 << from;
                if !entry.committed && (entry.ack_mask.count_ones() as usize) >= QUORUM_SIZE {
                    entry.committed = true;
                    self.commits_emitted += 1;
                    let val = entry.value;
                    while let Some(front) = self.inflight.get(&self.min_uncommitted_slot) {
                        if front.committed {
                            self.inflight.remove(&self.min_uncommitted_slot);
                            self.min_uncommitted_slot += 1;
                        } else {
                            break;
                        }
                    }
                    return Some((slot, val));
                }
                None
            }
        }
    }
}
