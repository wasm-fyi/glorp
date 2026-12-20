use bitflags::bitflags;
use smallvec::SmallVec;

pub const MAX_PIGGYBACK: usize = 8;
pub const INDIRECT_K: usize = 3;
pub const PROBE_INTERVAL_TICKS: u64 = 10;
pub const DIRECT_PING_TIMEOUT: u64 = 3;
pub const INDIRECT_PING_TIMEOUT: u64 = 4;
pub const BASE_SUSPECT_TIMEOUT: u64 = 24;

#[derive(Copy, Clone, Debug, PartialEq, Eq, PartialOrd, Ord)]
#[repr(u8)]
pub enum MemberStatus {
    Alive = 0,
    Suspect = 1,
    Dead = 2,
}

bitflags! {
    #[derive(Copy, Clone, Debug, PartialEq, Eq)]
    pub struct NodeFlags: u16 {
        const SEED        = 1 << 0;
        const GATEWAY     = 1 << 1;
        const COMPUTE     = 1 << 2;
        const STORAGE     = 1 << 3;
        const CRASHED     = 1 << 4;
        const PARTITIONED = 1 << 5;
    }
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub struct GossipUpdate {
    pub subject: u16,
    pub incarnation: u32,
    pub status: MemberStatus,
    pub flags: NodeFlags,
    pub source: u16,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub struct MemberEntry {
    pub id: u16,
    pub incarnation: u32,
    pub status: MemberStatus,
    pub flags: NodeFlags,
    pub last_change_tick: u64,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum PacketKind {
    Ping { seq: u32 },
    Ack { seq: u32 },
    PingReq { seq: u32, target: u16, requester: u16 },
    IndirectAck { seq: u32, target: u16, requester: u16 },
    Nack { seq: u32, target: u16, requester: u16 },
}

#[derive(Clone, Debug)]
pub struct SwimPacket {
    pub src: u16,
    pub dst: u16,
    pub kind: PacketKind,
    pub gossip: SmallVec<[GossipUpdate; MAX_PIGGYBACK]>,
}

#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub struct SuspectTimer {
    pub deadline_tick: u64,
    pub subject: u16,
    pub incarnation: u32,
}

impl Ord for SuspectTimer {
    fn cmp(&self, other: &Self) -> core::cmp::Ordering {
        self.deadline_tick
            .cmp(&other.deadline_tick)
            .then_with(|| self.subject.cmp(&other.subject))
            .then_with(|| self.incarnation.cmp(&other.incarnation))
    }
}

impl PartialOrd for SuspectTimer {
    fn partial_cmp(&self, other: &Self) -> Option<core::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Copy, Clone, Debug, Default)]
pub struct NodeStats {
    pub pings_sent: u32,
    pub acks_recv: u32,
    pub ping_reqs_sent: u32,
    pub indirect_acks_recv: u32,
    pub refutations: u32,
    pub suspect_marked: u32,
    pub dead_marked: u32,
    pub gossip_tx: u32,
    pub gossip_rx: u32,
}
