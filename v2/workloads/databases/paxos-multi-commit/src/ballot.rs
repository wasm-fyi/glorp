use core::cmp::Ordering;

pub const NUM_NODES: usize = 5;
pub const QUORUM_SIZE: usize = 3;
pub const WINDOW_SIZE: usize = 64;
pub const PIPELINE_DEPTH: usize = 12;
pub const KV_BUCKETS: usize = 64;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Ballot {
    pub round: u32,
    pub node_id: u16,
}

impl Ballot {
    pub const ZERO: Ballot = Ballot { round: 0, node_id: 0 };
}

impl Ord for Ballot {
    #[inline]
    fn cmp(&self, other: &Self) -> Ordering {
        self.round
            .cmp(&other.round)
            .then_with(|| self.node_id.cmp(&other.node_id))
    }
}

impl PartialOrd for Ballot {
    #[inline]
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
#[repr(u8)]
pub enum PaxosOp {
    Noop = 0,
    Put = 1,
    Add = 2,
    Delete = 3,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct CommandValue {
    pub client_id: u32,
    pub seq: u32,
    pub op: PaxosOp,
    pub key: u32,
    pub val: i64,
}

impl CommandValue {
    pub const NOOP: CommandValue = CommandValue {
        client_id: 0,
        seq: 0,
        op: PaxosOp::Noop,
        key: 0,
        val: 0,
    };

    pub fn crc32(&self) -> u32 {
        let mut h = crc32fast::Hasher::new();
        h.update(&self.client_id.to_le_bytes());
        h.update(&self.seq.to_le_bytes());
        h.update(&[self.op as u8]);
        h.update(&self.key.to_le_bytes());
        h.update(&self.val.to_le_bytes());
        h.finalize()
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct AcceptedEntry {
    pub slot: u64,
    pub ballot: Ballot,
    pub value: CommandValue,
}
