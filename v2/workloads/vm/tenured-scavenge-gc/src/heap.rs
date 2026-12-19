use smallvec::SmallVec;

pub const EDEN_CAP: usize = 64 * 1024;
pub const SURVIVOR_CAP: usize = 64 * 1024;
pub const OLD_CAP: usize = 256 * 1024;
pub const CARD_SHIFT: usize = 6; // 64-byte cards
pub const CARD_SIZE: usize = 1 << CARD_SHIFT;
pub const NUM_CARDS: usize = OLD_CAP / CARD_SIZE; // 4096 cards (simd128 scans 256 chunks of 16)
pub const TENURING_THRESHOLD: u8 = 3;

pub const GEN_MASK: u32 = 0xC000_0000;
pub const GEN_EDEN: u32 = 0x4000_0000;
pub const GEN_OLD: u32 = 0x8000_0000;
pub const OFF_MASK: u32 = 0x3FFF_FFFF;
pub const NULL_REF: u32 = 0;

// Object header layout (16 bytes, aligned to 8/16):
//   [0..4]   u32 flags: bit0=forwarded/marked, bit1=dead/filler, bits 8..15=age, bits 16..23=num_slots
//   [4..8]   u32 fwd_or_tag: forwarding GcRef during scavenge, or user type tag
//   [8..16]  u64 payload: scalar payload data
//   [16..]   u32[num_slots] child GcRefs
pub const HDR_BYTES: usize = 16;
pub const FLAG_MARKED: u32 = 1 << 0;
pub const FLAG_FILLER: u32 = 1 << 1;

#[inline(always)]
pub fn make_ref(gen_tag: u32, off: usize) -> u32 {
    gen_tag | (off as u32 & OFF_MASK)
}

#[inline(always)]
pub fn is_young(r: u32) -> bool {
    (r & GEN_MASK) == GEN_EDEN
}

#[inline(always)]
pub fn ref_off(r: u32) -> usize {
    (r & OFF_MASK) as usize
}

#[inline(always)]
pub fn obj_size(num_slots: u8) -> usize {
    let raw = HDR_BYTES + (num_slots as usize) * 4;
    (raw + 7) & !7
}

#[inline(always)]
pub fn read_u32(buf: &[u8], off: usize) -> u32 {
    u32::from_le_bytes([buf[off], buf[off + 1], buf[off + 2], buf[off + 3]])
}

#[inline(always)]
pub fn write_u32(buf: &mut [u8], off: usize, v: u32) {
    buf[off..off + 4].copy_from_slice(&v.to_le_bytes());
}

#[inline(always)]
pub fn read_u64(buf: &[u8], off: usize) -> u64 {
    u64::from_le_bytes([
        buf[off],
        buf[off + 1],
        buf[off + 2],
        buf[off + 3],
        buf[off + 4],
        buf[off + 5],
        buf[off + 6],
        buf[off + 7],
    ])
}

#[inline(always)]
pub fn write_u64(buf: &mut [u8], off: usize, v: u64) {
    buf[off..off + 8].copy_from_slice(&v.to_le_bytes());
}

#[inline(always)]
pub fn pack_flags(marked: bool, filler: bool, age: u8, num_slots: u8) -> u32 {
    (if marked { FLAG_MARKED } else { 0 })
        | (if filler { FLAG_FILLER } else { 0 })
        | ((age as u32) << 8)
        | ((num_slots as u32) << 16)
}

#[inline(always)]
pub fn unpack_age(flags: u32) -> u8 {
    ((flags >> 8) & 0xFF) as u8
}

#[inline(always)]
pub fn unpack_slots(flags: u32) -> u8 {
    ((flags >> 16) & 0xFF) as u8
}

pub struct GcHeap {
    pub eden: Vec<u8>,
    pub survivor: Vec<u8>,
    pub old: Vec<u8>,
    pub eden_top: usize,
    pub old_top: usize,
    pub card_table: Vec<u8>,
    pub card_first_obj: Vec<u32>,
    pub old_free_lists: [SmallVec<[u32; 16]>; 6], // size classes: 16, 24, 32, 40, 48, 56 bytes
    pub roots: Vec<u32>,
    pub minor_gcs: u64,
    pub major_gcs: u64,
    pub promoted_objs: u64,
    pub dirty_cards_scanned: u64,
    pub alloc_count: u64,
    pub live_old_bytes: usize,
}

impl GcHeap {
    pub fn new() -> Self {
        Self {
            eden: vec![0u8; EDEN_CAP],
            survivor: vec![0u8; SURVIVOR_CAP],
            old: vec![0u8; OLD_CAP],
            eden_top: 0,
            old_top: 0,
            card_table: vec![0u8; NUM_CARDS],
            card_first_obj: vec![u32::MAX; NUM_CARDS],
            old_free_lists: Default::default(),
            roots: Vec::with_capacity(256),
            minor_gcs: 0,
            major_gcs: 0,
            promoted_objs: 0,
            dirty_cards_scanned: 0,
            alloc_count: 0,
            live_old_bytes: 0,
        }
    }

    #[inline(always)]
    pub fn write_header(&mut self, gen_tag: u32, off: usize, flags: u32, tag: u32, payload: u64) {
        let buf = if gen_tag == GEN_EDEN {
            &mut self.eden
        } else {
            &mut self.old
        };
        write_u32(buf, off, flags);
        write_u32(buf, off + 4, tag);
        write_u64(buf, off + 8, payload);
        let nslots = unpack_slots(flags) as usize;
        for s in 0..nslots {
            write_u32(buf, off + HDR_BYTES + s * 4, NULL_REF);
        }
    }

    #[inline(always)]
    pub fn read_slot(&self, r: u32, slot: usize) -> u32 {
        let off = ref_off(r) + HDR_BYTES + slot * 4;
        if is_young(r) {
            read_u32(&self.eden, off)
        } else {
            read_u32(&self.old, off)
        }
    }

    #[inline(always)]
    pub fn read_payload(&self, r: u32) -> u64 {
        let off = ref_off(r) + 8;
        if is_young(r) {
            read_u64(&self.eden, off)
        } else {
            read_u64(&self.old, off)
        }
    }

    // Write barrier: updates slot and dirties the card if old-gen points to young-gen
    #[inline(always)]
    pub fn write_slot(&mut self, owner: u32, slot: usize, val: u32) {
        let off = ref_off(owner);
        let slot_off = off + HDR_BYTES + slot * 4;
        if is_young(owner) {
            write_u32(&mut self.eden, slot_off, val);
        } else {
            write_u32(&mut self.old, slot_off, val);
            if is_young(val) {
                self.card_table[off >> CARD_SHIFT] = 1;
            }
        }
    }

    pub fn alloc_old_raw(&mut self, num_slots: u8) -> Option<usize> {
        let sz = obj_size(num_slots);
        let class_idx = (sz - HDR_BYTES) / 8;
        if class_idx < self.old_free_lists.len() {
            if let Some(off) = self.old_free_lists[class_idx].pop() {
                self.live_old_bytes += sz;
                return Some(off as usize);
            }
        }

        // Prevent objects from straddling 64-byte card boundaries
        let in_card = self.old_top & (CARD_SIZE - 1);
        if in_card + sz > CARD_SIZE {
            let pad = CARD_SIZE - in_card;
            if self.old_top + pad + sz > OLD_CAP {
                return None;
            }
            if pad >= HDR_BYTES {
                let filler_slots = ((pad - HDR_BYTES) / 4) as u8;
                let f_off = self.old_top;
                write_u32(&mut self.old, f_off, pack_flags(false, true, 0, filler_slots));
                write_u32(&mut self.old, f_off + 4, 0);
                write_u64(&mut self.old, f_off + 8, 0);
                let c = f_off >> CARD_SHIFT;
                if self.card_first_obj[c] == u32::MAX {
                    self.card_first_obj[c] = f_off as u32;
                }
            }
            self.old_top += pad;
        }

        if self.old_top + sz > OLD_CAP {
            return None;
        }
        let off = self.old_top;
        self.old_top += sz;
        self.live_old_bytes += sz;
        let card = off >> CARD_SHIFT;
        if self.card_first_obj[card] == u32::MAX || (off as u32) < self.card_first_obj[card] {
            self.card_first_obj[card] = off as u32;
        }
        Some(off)
    }
}
