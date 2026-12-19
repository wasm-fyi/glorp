use core::arch::wasm32::*;
use smallvec::SmallVec;

pub const WIDTH: usize = 15;
pub const KSUF_TAG: u8 = 64;
pub const LAYER_TAG: u8 = 128;

pub type NodeId = usize;

#[inline]
pub fn extract_ikey(bytes: &[u8]) -> u64 {
    let mut buf = [0u8; 8];
    let n = bytes.len().min(8);
    buf[..n].copy_from_slice(&bytes[..n]);
    u64::from_be_bytes(buf)
}

#[inline]
pub fn keylenx_from_slice(bytes: &[u8]) -> u8 {
    if bytes.len() <= 8 {
        bytes.len() as u8
    } else {
        KSUF_TAG
    }
}

#[inline]
pub fn simd_bytes_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let len = a.len();
    let mut i = 0usize;
    while i + 16 <= len {
        let va = unsafe { v128_load(a.as_ptr().add(i) as *const v128) };
        let vb = unsafe { v128_load(b.as_ptr().add(i) as *const v128) };
        if i8x16_bitmask(u8x16_eq(va, vb)) != 0xFFFF {
            return false;
        }
        i += 16;
    }
    a[i..] == b[i..]
}

#[derive(Clone)]
pub enum LeafSlotVal {
    Empty,
    Value(u64),
    Layer(NodeId),
}

#[derive(Clone)]
pub struct LeafEntry {
    pub ikey: u64,
    pub keylenx: u8, // 0..=8 inline len, 64 suffix, 128 deeper layer
    pub val: LeafSlotVal,
    pub suffix: SmallVec<[u8; 24]>,
}

impl LeafEntry {
    pub fn empty() -> Self {
        Self {
            ikey: 0,
            keylenx: 0,
            val: LeafSlotVal::Empty,
            suffix: SmallVec::new(),
        }
    }
}

/// Masstree 64-bit permutation word for WIDTH = 15:
/// bits 0..4: count (0..=15)
/// bits 4*(pos+1) .. 4*(pos+2): physical slot index (0..=14)
#[derive(Clone, Copy)]
pub struct Permuter(pub u64);

impl Permuter {
    pub fn new() -> Self {
        // Initial free slots stacked in upper nibbles: slot 0 at pos 0, ..., 14 at pos 14
        let mut p = 0u64;
        for i in 0..WIDTH {
            p |= (i as u64) << ((i + 1) * 4);
        }
        Self(p)
    }

    #[inline]
    pub fn size(self) -> usize {
        (self.0 & 0xF) as usize
    }

    #[inline]
    pub fn get(self, pos: usize) -> usize {
        ((self.0 >> ((pos + 1) * 4)) & 0xF) as usize
    }

    #[inline]
    pub fn set_size(&mut self, n: usize) {
        self.0 = (self.0 & !0xFu64) | (n as u64 & 0xF);
    }

    /// Allocate a free physical slot (stored at position `size`) and insert it at logical `pos`
    pub fn insert_from_back(&mut self, pos: usize) -> usize {
        let n = self.size();
        debug_assert!(n < WIDTH);
        let slot = self.get(n);
        for i in (pos..n).rev() {
            let v = self.get(i);
            let sh = (i + 2) * 4;
            self.0 = (self.0 & !(0xFu64 << sh)) | ((v as u64) << sh);
        }
        let psh = (pos + 1) * 4;
        self.0 = (self.0 & !(0xFu64 << psh)) | ((slot as u64) << psh);
        self.set_size(n + 1);
        slot
    }

    /// Remove logical position `pos` and return its freed physical slot to position `n-1`
    pub fn remove_at(&mut self, pos: usize) -> usize {
        let n = self.size();
        debug_assert!(pos < n);
        let freed = self.get(pos);
        for i in pos..(n - 1) {
            let nxt = self.get(i + 1);
            let shift = (i + 1) * 4;
            self.0 = (self.0 & !(0xFu64 << shift)) | ((nxt as u64) << shift);
        }
        let last_shift = n * 4;
        self.0 = (self.0 & !(0xFu64 << last_shift)) | ((freed as u64) << last_shift);
        self.set_size(n - 1);
        freed
    }
}

#[derive(Clone)]
pub struct LeafNode {
    pub perm: Permuter,
    pub entries: [LeafEntry; WIDTH],
    pub next: Option<NodeId>,
    pub prev: Option<NodeId>,
}

impl LeafNode {
    pub fn new() -> Self {
        Self {
            perm: Permuter::new(),
            entries: core::array::from_fn(|_| LeafEntry::empty()),
            next: None,
            prev: None,
        }
    }

    /// Compare (ikey, is_long) against entry at physical slot
    #[inline]
    pub fn cmp_slot(&self, slot: usize, ikey: u64, is_long: bool) -> core::cmp::Ordering {
        let e = &self.entries[slot];
        match ikey.cmp(&e.ikey) {
            core::cmp::Ordering::Equal => {
                let e_long = e.keylenx > 8;
                is_long.cmp(&e_long)
            }
            ord => ord,
        }
    }

    /// Lower-bound search over logical positions 0..perm.size()
    pub fn lower_bound(&self, ikey: u64, is_long: bool) -> (usize, bool) {
        let n = self.perm.size();
        let mut lo = 0usize;
        let mut hi = n;
        while lo < hi {
            let mid = (lo + hi) >> 1;
            let slot = self.perm.get(mid);
            match self.cmp_slot(slot, ikey, is_long) {
                core::cmp::Ordering::Less => hi = mid,
                core::cmp::Ordering::Greater => lo = mid + 1,
                core::cmp::Ordering::Equal => return (mid, true),
            }
        }
        (lo, false)
    }
}

#[derive(Clone)]
pub struct InteriorNode {
    pub nkeys: usize,
    pub ikeys: [u64; WIDTH],
    pub is_long: [bool; WIDTH],
    pub children: [NodeId; WIDTH + 1],
}

impl InteriorNode {
    pub fn new() -> Self {
        Self {
            nkeys: 0,
            ikeys: [0u64; WIDTH],
            is_long: [false; WIDTH],
            children: [0usize; WIDTH + 1],
        }
    }

    pub fn find_child_idx(&self, ikey: u64, long_flag: bool) -> usize {
        let mut lo = 0usize;
        let mut hi = self.nkeys;
        while lo < hi {
            let mid = (lo + hi) >> 1;
            let cmp = match ikey.cmp(&self.ikeys[mid]) {
                core::cmp::Ordering::Equal => long_flag.cmp(&self.is_long[mid]),
                o => o,
            };
            if cmp == core::cmp::Ordering::Less {
                hi = mid;
            } else {
                lo = mid + 1;
            }
        }
        lo
    }
}

#[derive(Clone)]
pub enum Node {
    Leaf(LeafNode),
    Interior(InteriorNode),
}
