use bytes::{BufMut, BytesMut};
use smallvec::SmallVec;

pub const FRAME_ACK: u64 = 0x02;
pub const FRAME_ACK_ECN: u64 = 0x03;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AckCodecError {
    Truncated,
    InvalidFrameType,
    UnderflowRange,
}

/// RFC 9000 Section 16 variable-length integer encoder (1, 2, 4, or 8 bytes, up to 2^62 - 1).
#[inline]
pub fn put_quic_varint(buf: &mut BytesMut, v: u64) {
    if v < (1u64 << 6) {
        buf.put_u8(v as u8);
    } else if v < (1u64 << 14) {
        buf.put_u16((v as u16) | 0x4000);
    } else if v < (1u64 << 30) {
        buf.put_u32((v as u32) | 0x8000_0000);
    } else {
        buf.put_u64((v & 0x3fff_ffff_ffff_ffff) | 0xc000_0000_0000_0000);
    }
}

/// RFC 9000 Section 16 variable-length integer decoder.
#[inline]
pub fn get_quic_varint(slice: &[u8], pos: &mut usize) -> Result<u64, AckCodecError> {
    if *pos >= slice.len() {
        return Err(AckCodecError::Truncated);
    }
    let first = slice[*pos];
    let prefix = first >> 6;
    let len = 1usize << prefix;
    if *pos + len > slice.len() {
        return Err(AckCodecError::Truncated);
    }
    let mut val = (first & 0x3f) as u64;
    for i in 1..len {
        val = (val << 8) | (slice[*pos + i] as u64);
    }
    *pos += len;
    Ok(val)
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct EcnCounts {
    pub ect0: u64,
    pub ect1: u64,
    pub ecn_ce: u64,
}

/// Sorted, disjoint, coalesced inclusive packet number intervals `[start, end]`.
#[derive(Debug, Clone, Default)]
pub struct AckRangeList {
    ranges: SmallVec<[(u64, u64); 16]>,
}

impl AckRangeList {
    pub fn new() -> Self {
        Self {
            ranges: SmallVec::new(),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.ranges.is_empty()
    }

    pub fn ranges(&self) -> &[(u64, u64)] {
        &self.ranges
    }

    /// Insert a single received packet number, coalescing adjacent intervals.
    pub fn insert(&mut self, pn: u64) {
        self.insert_range(pn, pn);
    }

    /// Insert inclusive range `[lo, hi]`, maintaining sorted disjoint invariant.
    pub fn insert_range(&mut self, mut lo: u64, mut hi: u64) {
        if lo > hi {
            return;
        }
        let mut idx = 0usize;
        while idx < self.ranges.len() && self.ranges[idx].1.saturating_add(1) < lo {
            idx += 1;
        }
        let merge_start = idx;
        while idx < self.ranges.len() && self.ranges[idx].0 <= hi.saturating_add(1) {
            lo = lo.min(self.ranges[idx].0);
            hi = hi.max(self.ranges[idx].1);
            idx += 1;
        }
        if merge_start == idx {
            self.ranges.insert(merge_start, (lo, hi));
        } else {
            self.ranges[merge_start] = (lo, hi);
            if idx > merge_start + 1 {
                self.ranges.drain((merge_start + 1)..idx);
            }
        }
        // Keep bounded to the most recent 64 disjoint ranges (RFC 9000 receiver policy).
        if self.ranges.len() > 64 {
            let excess = self.ranges.len() - 64;
            self.ranges.drain(0..excess);
        }
    }
}

#[derive(Debug, Clone)]
pub struct AckFrame {
    pub largest_acked: u64,
    pub ack_delay_encoded: u64,
    /// Descending inclusive ranges `[start, end]` (matching RFC 9000 wire order).
    pub ranges: SmallVec<[(u64, u64); 16]>,
    pub ecn: Option<EcnCounts>,
}

impl AckFrame {
    /// Encode RFC 9000 §19.3 ACK (0x02) or ACK_ECN (0x03) frame from an `AckRangeList`.
    pub fn encode_from_list(
        list: &AckRangeList,
        ack_delay_encoded: u64,
        ecn: Option<EcnCounts>,
        out: &mut BytesMut,
    ) -> bool {
        if list.is_empty() {
            return false;
        }
        let r = list.ranges();
        let top = r.len() - 1;
        let largest_acked = r[top].1;
        let first_ack_range = r[top].1 - r[top].0;
        let range_count = top as u64;

        put_quic_varint(out, if ecn.is_some() { FRAME_ACK_ECN } else { FRAME_ACK });
        put_quic_varint(out, largest_acked);
        put_quic_varint(out, ack_delay_encoded);
        put_quic_varint(out, range_count);
        put_quic_varint(out, first_ack_range);

        let mut prev_smallest = r[top].0;
        for i in (0..top).rev() {
            let (lo, hi) = r[i];
            // RFC 9000 §19.3.1: Gap = prev_smallest - hi - 2
            let gap = prev_smallest - hi - 2;
            let ack_range_len = hi - lo;
            put_quic_varint(out, gap);
            put_quic_varint(out, ack_range_len);
            prev_smallest = lo;
        }

        if let Some(e) = ecn {
            put_quic_varint(out, e.ect0);
            put_quic_varint(out, e.ect1);
            put_quic_varint(out, e.ecn_ce);
        }
        true
    }

    /// Decode RFC 9000 §19.3 ACK / ACK_ECN wire frame.
    pub fn decode(wire: &[u8]) -> Result<Self, AckCodecError> {
        let mut pos = 0usize;
        let ftype = get_quic_varint(wire, &mut pos)?;
        if ftype != FRAME_ACK && ftype != FRAME_ACK_ECN {
            return Err(AckCodecError::InvalidFrameType);
        }
        let largest_acked = get_quic_varint(wire, &mut pos)?;
        let ack_delay_encoded = get_quic_varint(wire, &mut pos)?;
        let range_count = get_quic_varint(wire, &mut pos)?;
        let first_ack_range = get_quic_varint(wire, &mut pos)?;

        if first_ack_range > largest_acked {
            return Err(AckCodecError::UnderflowRange);
        }

        let mut ranges: SmallVec<[(u64, u64); 16]> = SmallVec::new();
        let mut smallest = largest_acked - first_ack_range;
        ranges.push((smallest, largest_acked));

        for _ in 0..range_count {
            let gap = get_quic_varint(wire, &mut pos)?;
            let ack_range_len = get_quic_varint(wire, &mut pos)?;
            let gap_span = gap.checked_add(2).ok_or(AckCodecError::UnderflowRange)?;
            if gap_span > smallest {
                return Err(AckCodecError::UnderflowRange);
            }
            let hi = smallest - gap_span;
            if ack_range_len > hi {
                return Err(AckCodecError::UnderflowRange);
            }
            let lo = hi - ack_range_len;
            ranges.push((lo, hi));
            smallest = lo;
        }

        let ecn = if ftype == FRAME_ACK_ECN {
            let ect0 = get_quic_varint(wire, &mut pos)?;
            let ect1 = get_quic_varint(wire, &mut pos)?;
            let ecn_ce = get_quic_varint(wire, &mut pos)?;
            Some(EcnCounts { ect0, ect1, ecn_ce })
        } else {
            None
        };

        Ok(AckFrame {
            largest_acked,
            ack_delay_encoded,
            ranges,
            ecn,
        })
    }
}
