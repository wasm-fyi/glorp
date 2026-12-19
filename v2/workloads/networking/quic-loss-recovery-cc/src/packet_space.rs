use crate::ack_frame::EcnCounts;

/// RFC 9000 / RFC 9002 Packet Number Spaces.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(usize)]
pub enum PacketSpace {
    Initial = 0,
    Handshake = 1,
    ApplicationData = 2,
}

impl PacketSpace {
    pub const ALL: [PacketSpace; 3] = [
        PacketSpace::Initial,
        PacketSpace::Handshake,
        PacketSpace::ApplicationData,
    ];

    #[inline]
    pub fn index(self) -> usize {
        self as usize
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PacketStatus {
    InFlight,
    Acked,
    DeclaredLost,
}

#[derive(Debug, Clone, Copy)]
pub struct SentPacket {
    pub pn: u64,
    pub time_sent_us: u64,
    pub size_bytes: u32,
    pub ack_eliciting: bool,
    pub in_flight: bool,
    pub is_crypto: bool,
    pub stream_seq: u32,
    pub status: PacketStatus,
}

const RING_CAP: usize = 2048;
const RING_MASK: usize = RING_CAP - 1;

/// Fixed-capacity ring buffer of sent packets for one QUIC Packet Number Space.
/// Supports O(1) push, O(1) head compaction, and O(log N) / direct-index lookup by packet number.
pub struct SentPacketRing {
    slots: Vec<Option<SentPacket>>,
    head: usize,
    len: usize,
    pub discarded: bool,
    pub largest_sent_pn: Option<u64>,
    pub largest_acked_pn: Option<u64>,
    pub loss_time_us: Option<u64>,
    pub time_of_last_ack_eliciting_us: u64,
    pub ack_eliciting_in_flight: u32,
    pub bytes_in_flight: u64,
    pub last_ecn: EcnCounts,
}

impl SentPacketRing {
    pub fn new() -> Self {
        Self {
            slots: vec![None; RING_CAP],
            head: 0,
            len: 0,
            discarded: false,
            largest_sent_pn: None,
            largest_acked_pn: None,
            loss_time_us: None,
            time_of_last_ack_eliciting_us: 0,
            ack_eliciting_in_flight: 0,
            bytes_in_flight: 0,
            last_ecn: EcnCounts::default(),
        }
    }

    pub fn push(&mut self, pkt: SentPacket) {
        if self.len == RING_CAP {
            // Evict oldest resolved slot if ring reached capacity.
            self.slots[self.head] = None;
            self.head = (self.head + 1) & RING_MASK;
            self.len -= 1;
        }
        let idx = (self.head + self.len) & RING_MASK;
        self.slots[idx] = Some(pkt);
        self.len += 1;
        self.largest_sent_pn = Some(pkt.pn);
        if pkt.in_flight {
            self.bytes_in_flight += pkt.size_bytes as u64;
            if pkt.ack_eliciting {
                self.ack_eliciting_in_flight += 1;
                self.time_of_last_ack_eliciting_us = pkt.time_sent_us;
            }
        }
    }

    #[inline]
    pub fn len(&self) -> usize {
        self.len
    }

    #[inline]
    pub fn get_at(&self, offset: usize) -> Option<&SentPacket> {
        if offset >= self.len {
            return None;
        }
        let idx = (self.head + offset) & RING_MASK;
        self.slots[idx].as_ref()
    }

    #[inline]
    pub fn get_at_mut(&mut self, offset: usize) -> Option<&mut SentPacket> {
        if offset >= self.len {
            return None;
        }
        let idx = (self.head + offset) & RING_MASK;
        self.slots[idx].as_mut()
    }

    /// Binary search by monotonically increasing packet number inside the ring.
    pub fn find_offset_by_pn(&self, pn: u64) -> Option<usize> {
        let mut lo = 0usize;
        let mut hi = self.len;
        while lo < hi {
            let mid = lo + ((hi - lo) >> 1);
            let Some(pkt) = self.get_at(mid) else {
                return None;
            };
            if pkt.pn < pn {
                lo = mid + 1;
            } else if pkt.pn > pn {
                hi = mid;
            } else {
                return Some(mid);
            }
        }
        None
    }

    /// Reclaim prefix of packets that are already acked or declared lost.
    pub fn compact_head(&mut self) {
        while self.len > 0 {
            let should_pop = match self.slots[self.head] {
                None => true,
                Some(p) => p.status != PacketStatus::InFlight,
            };
            if !should_pop {
                break;
            }
            self.slots[self.head] = None;
            self.head = (self.head + 1) & RING_MASK;
            self.len -= 1;
        }
    }

    /// Discard this packet number space (RFC 9002 §6.2.2) and return bytes removed from flight.
    pub fn discard(&mut self) -> u64 {
        let removed_bytes = self.bytes_in_flight;
        for i in 0..self.len {
            let idx = (self.head + i) & RING_MASK;
            self.slots[idx] = None;
        }
        self.head = 0;
        self.len = 0;
        self.discarded = true;
        self.loss_time_us = None;
        self.time_of_last_ack_eliciting_us = 0;
        self.ack_eliciting_in_flight = 0;
        self.bytes_in_flight = 0;
        removed_bytes
    }
}
