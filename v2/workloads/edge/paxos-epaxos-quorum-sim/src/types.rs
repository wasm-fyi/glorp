use smallvec::SmallVec;

pub type ReplicaId = u8;
pub type Slot = u32;
pub type Deps = SmallVec<[InstanceId; 8]>;

#[derive(Copy, Clone, Debug, Eq, PartialEq, Ord, PartialOrd, Hash)]
pub struct InstanceId {
    pub replica: ReplicaId,
    pub slot: Slot,
}

#[derive(Copy, Clone, Debug, Eq, PartialEq, Ord, PartialOrd, Hash)]
pub struct Ballot {
    pub epoch: u32,
    pub round: u32,
    pub replica: ReplicaId,
}

impl Ballot {
    pub const fn initial(replica: ReplicaId) -> Self {
        Self {
            epoch: 0,
            round: 0,
            replica,
        }
    }

    pub const fn next_for(&self, replica: ReplicaId) -> Self {
        Self {
            epoch: self.epoch,
            round: self.round + 1,
            replica,
        }
    }
}

#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash)]
pub enum Command {
    Put { key: u16, val: u64 },
    Get { key: u16 },
    Add { key: u16, delta: i64 },
    Cas { key: u16, expected: u64, new_val: u64 },
    MultiPut { k1: u16, v1: u64, k2: u16, v2: u64 },
    RangeRead { lo: u16, hi: u16 },
    Noop,
}

impl Command {
    pub fn is_write(&self) -> bool {
        !matches!(self, Command::Get { .. } | Command::RangeRead { .. } | Command::Noop)
    }

    pub fn touches_key(&self, k: u16) -> bool {
        match *self {
            Command::Put { key, .. }
            | Command::Get { key }
            | Command::Add { key, .. }
            | Command::Cas { key, .. } => key == k,
            Command::MultiPut { k1, k2, .. } => k1 == k || k2 == k,
            Command::RangeRead { lo, hi } => k >= lo && k <= hi,
            Command::Noop => false,
        }
    }

    /// Two commands interfere iff at least one is a write and their key footprints overlap.
    pub fn interferes_with(&self, other: &Command) -> bool {
        if matches!(self, Command::Noop) || matches!(other, Command::Noop) {
            return false;
        }
        if !self.is_write() && !other.is_write() {
            return false;
        }
        match (*self, *other) {
            (Command::RangeRead { lo, hi }, o) | (o, Command::RangeRead { lo, hi }) => match o {
                Command::Put { key, .. }
                | Command::Get { key }
                | Command::Add { key, .. }
                | Command::Cas { key, .. } => key >= lo && key <= hi,
                Command::MultiPut { k1, k2, .. } => (k1 >= lo && k1 <= hi) || (k2 >= lo && k2 <= hi),
                Command::RangeRead { lo: lo2, hi: hi2 } => lo <= hi2 && lo2 <= hi,
                Command::Noop => false,
            },
            (Command::MultiPut { k1, k2, .. }, o) | (o, Command::MultiPut { k1, k2, .. }) => {
                o.touches_key(k1) || o.touches_key(k2)
            }
            (a, b) => {
                let ka = match a {
                    Command::Put { key, .. }
                    | Command::Get { key }
                    | Command::Add { key, .. }
                    | Command::Cas { key, .. } => key,
                    _ => return false,
                };
                b.touches_key(ka)
            }
        }
    }

    pub fn key_footprint(&self) -> SmallVec<[u16; 8]> {
        let mut out = SmallVec::new();
        match *self {
            Command::Put { key, .. }
            | Command::Get { key }
            | Command::Add { key, .. }
            | Command::Cas { key, .. } => out.push(key),
            Command::MultiPut { k1, k2, .. } => {
                out.push(k1);
                if k2 != k1 {
                    out.push(k2);
                }
            }
            Command::RangeRead { lo, hi } => {
                for k in lo..=hi {
                    out.push(k);
                }
            }
            Command::Noop => {}
        }
        out
    }
}

#[derive(Copy, Clone, Debug, Eq, PartialEq, Ord, PartialOrd)]
pub enum Status {
    Empty = 0,
    PreAccepted = 1,
    Accepted = 2,
    Committed = 3,
    Executed = 4,
}

pub fn normalize_deps(deps: &mut Deps, self_id: InstanceId) {
    deps.retain(|d| *d != self_id);
    deps.sort_unstable();
    deps.dedup();
}

pub fn merge_deps(dst: &mut Deps, src: &[InstanceId], self_id: InstanceId) {
    for &d in src {
        if d != self_id && !dst.contains(&d) {
            dst.push(d);
        }
    }
    dst.sort_unstable();
    dst.dedup();
}
