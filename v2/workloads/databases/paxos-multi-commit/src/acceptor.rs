use smallvec::SmallVec;
use xxhash_rust::xxh3::xxh3_64;

use crate::ballot::{AcceptedEntry, Ballot, CommandValue, PaxosOp, KV_BUCKETS, WINDOW_SIZE};

#[derive(Clone, Copy, Debug)]
pub struct SlotState {
    pub slot: u64,
    pub accepted_ballot: Ballot,
    pub accepted_value: Option<CommandValue>,
    pub committed_value: Option<CommandValue>,
}

impl SlotState {
    const fn empty() -> Self {
        Self {
            slot: 0,
            accepted_ballot: Ballot::ZERO,
            accepted_value: None,
            committed_value: None,
        }
    }
}

pub struct KvStateMachine {
    pub values: [i64; KV_BUCKETS],
    pub present: [u8; KV_BUCKETS],
    pub applied_slots: u64,
    pub noops_skipped: u64,
}

impl KvStateMachine {
    pub fn new() -> Self {
        Self {
            values: [0; KV_BUCKETS],
            present: [0; KV_BUCKETS],
            applied_slots: 0,
            noops_skipped: 0,
        }
    }

    pub fn apply(&mut self, cmd: CommandValue) {
        let idx = (cmd.key as usize) & (KV_BUCKETS - 1);
        match cmd.op {
            PaxosOp::Noop => {
                self.noops_skipped += 1;
            }
            PaxosOp::Put => {
                self.values[idx] = cmd.val;
                self.present[idx] = 1;
            }
            PaxosOp::Add => {
                if self.present[idx] == 0 {
                    self.present[idx] = 1;
                    self.values[idx] = cmd.val;
                } else {
                    self.values[idx] = self.values[idx].wrapping_add(cmd.val);
                }
            }
            PaxosOp::Delete => {
                self.values[idx] = 0;
                self.present[idx] = 0;
            }
        }
        self.applied_slots += 1;
    }

    pub fn digest(&self) -> u64 {
        let mut buf = [0u8; KV_BUCKETS * 9 + 16];
        let mut pos = 0usize;
        for i in 0..KV_BUCKETS {
            buf[pos..pos + 8].copy_from_slice(&self.values[i].to_le_bytes());
            buf[pos + 8] = self.present[i];
            pos += 9;
        }
        buf[pos..pos + 8].copy_from_slice(&self.applied_slots.to_le_bytes());
        buf[pos + 8..pos + 16].copy_from_slice(&self.noops_skipped.to_le_bytes());
        xxh3_64(&buf)
    }
}

pub enum Phase1bReply {
    Promise {
        from: usize,
        ballot: Ballot,
        accepted: SmallVec<[AcceptedEntry; 16]>,
        committed_watermark: u64,
    },
    Nack {
        _from: usize,
        promised: Ballot,
        attempted: Ballot,
    },
}

pub enum Phase2bReply {
    Accepted {
        from: usize,
        ballot: Ballot,
        slot: u64,
        val_crc: u32,
    },
    Nack {
        _from: usize,
        _slot: u64,
        promised: Ballot,
        attempted: Ballot,
    },
}

pub struct Acceptor {
    pub node_id: usize,
    pub promised_ballot: Ballot,
    pub window_base: u64, // lowest uncommitted slot (all slots < window_base are committed & applied)
    pub max_accepted_slot: u64,
    pub slots: [SlotState; WINDOW_SIZE],
    pub fsm: KvStateMachine,
    pub preemptions_sent: u32,
}

impl Acceptor {
    pub fn new(node_id: usize) -> Self {
        Self {
            node_id,
            promised_ballot: Ballot::ZERO,
            window_base: 1,
            max_accepted_slot: 0,
            slots: [SlotState::empty(); WINDOW_SIZE],
            fsm: KvStateMachine::new(),
            preemptions_sent: 0,
        }
    }

    #[inline]
    fn slot_idx(slot: u64) -> usize {
        (slot as usize) & (WINDOW_SIZE - 1)
    }

    pub fn on_prepare(&mut self, ballot: Ballot, from_slot: u64) -> Phase1bReply {
        if ballot < self.promised_ballot {
            self.preemptions_sent += 1;
            return Phase1bReply::Nack {
                _from: self.node_id,
                promised: self.promised_ballot,
                attempted: ballot,
            };
        }
        self.promised_ballot = ballot;

        let start = from_slot.max(self.window_base);
        let end = self.max_accepted_slot.min(self.window_base + WINDOW_SIZE as u64 - 1);
        let mut accepted = SmallVec::new();

        if start <= end {
            for s in start..=end {
                let st = &self.slots[Self::slot_idx(s)];
                if st.slot == s {
                    if let Some(v) = st.committed_value.or(st.accepted_value) {
                        let b = if st.committed_value.is_some() {
                            Ballot {
                                round: u32::MAX / 2,
                                node_id: 0,
                            }
                        } else {
                            st.accepted_ballot
                        };
                        accepted.push(AcceptedEntry {
                            slot: s,
                            ballot: b,
                            value: v,
                        });
                    }
                }
            }
        }

        Phase1bReply::Promise {
            from: self.node_id,
            ballot,
            accepted,
            committed_watermark: self.window_base - 1,
        }
    }

    pub fn on_accept(&mut self, ballot: Ballot, slot: u64, value: CommandValue) -> Phase2bReply {
        if ballot < self.promised_ballot {
            self.preemptions_sent += 1;
            return Phase2bReply::Nack {
                _from: self.node_id,
                _slot: slot,
                promised: self.promised_ballot,
                attempted: ballot,
            };
        }
        if ballot > self.promised_ballot {
            self.promised_ballot = ballot;
        }
        if slot < self.window_base || slot >= self.window_base + WINDOW_SIZE as u64 {
            return Phase2bReply::Nack {
                _from: self.node_id,
                _slot: slot,
                promised: self.promised_ballot,
                attempted: ballot,
            };
        }

        let idx = Self::slot_idx(slot);
        let st = &mut self.slots[idx];
        if st.slot != slot {
            *st = SlotState {
                slot,
                accepted_ballot: ballot,
                accepted_value: Some(value),
                committed_value: None,
            };
        } else if st.committed_value.is_none() && ballot >= st.accepted_ballot {
            st.accepted_ballot = ballot;
            st.accepted_value = Some(value);
        }
        if slot > self.max_accepted_slot {
            self.max_accepted_slot = slot;
        }

        Phase2bReply::Accepted {
            from: self.node_id,
            ballot,
            slot,
            val_crc: value.crc32(),
        }
    }

    pub fn on_commit(&mut self, slot: u64, value: CommandValue) -> Result<(), u64> {
        if slot < self.window_base {
            return Ok(());
        }
        if slot >= self.window_base + WINDOW_SIZE as u64 {
            return Ok(());
        }
        let idx = Self::slot_idx(slot);
        let st = &mut self.slots[idx];
        if st.slot == slot {
            if let Some(prev) = st.committed_value {
                if prev != value {
                    return Err(0xDEAD_1001);
                }
            }
        } else {
            *st = SlotState::empty();
            st.slot = slot;
        }
        st.committed_value = Some(value);
        st.accepted_value = Some(value);
        if slot > self.max_accepted_slot {
            self.max_accepted_slot = slot;
        }

        // Advance sliding commit window & apply contiguous committed prefix
        while self.window_base <= self.max_accepted_slot {
            let widx = Self::slot_idx(self.window_base);
            let wst = &mut self.slots[widx];
            if wst.slot == self.window_base {
                if let Some(cv) = wst.committed_value {
                    self.fsm.apply(cv);
                    *wst = SlotState::empty();
                    self.window_base += 1;
                    continue;
                }
            }
            break;
        }
        Ok(())
    }
}
