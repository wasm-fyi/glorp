use bitflags::bitflags;
use core::arch::wasm32::*;

pub const BELT_LEN: usize = 16;
pub const SPILL_SLOTS: usize = 64;
pub const SCRATCH_SIZE: usize = 4096;
pub const MEM_SIZE: usize = 4096;

bitflags! {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct BeltMeta: u8 {
        const VALID = 0x00;
        const NAR   = 0x01; // Not-a-Result (deferred speculative fault)
        const NONE  = 0x02; // Speculative empty / predicate-off
    }
}

#[derive(Clone, Copy, Default)]
pub struct BeltDrop {
    pub val: i64,
    pub tag: u8,
}

#[derive(Clone, Copy)]
pub struct SpillerFrame {
    pub saved_vals: [i64; BELT_LEN],
    pub saved_tags: [u8; BELT_LEN],
    pub ret_pc: usize,
}

pub struct MillBelt {
    pub vals: [i64; BELT_LEN],
    pub tags: [u8; BELT_LEN],
    pub spill_vals: [i64; SPILL_SLOTS],
    pub spill_tags: [u8; SPILL_SLOTS],
    pub frames: Vec<SpillerFrame>,
    pub scratch: [u8; SCRATCH_SIZE],
    pub mem: [i64; MEM_SIZE / 8],

    // Stats
    pub belt_shifts: u64,
    pub nar_generated: u64,
    pub nar_rescued: u64,
    pub spills: u64,
    pub fills: u64,
    pub simd_belt_ops: u64,
}

impl MillBelt {
    pub fn new() -> Self {
        let mut mem = [0i64; MEM_SIZE / 8];
        for (i, slot) in mem.iter_mut().enumerate() {
            *slot = ((i as i64) * 13 + 7) ^ 0x5A5A;
        }
        Self {
            vals: [0; BELT_LEN],
            tags: [BeltMeta::NONE.bits(); BELT_LEN],
            spill_vals: [0; SPILL_SLOTS],
            spill_tags: [BeltMeta::NONE.bits(); SPILL_SLOTS],
            frames: Vec::with_capacity(16),
            scratch: [0; SCRATCH_SIZE],
            mem,
            belt_shifts: 0,
            nar_generated: 0,
            nar_rescued: 0,
            spills: 0,
            fills: 0,
            simd_belt_ops: 0,
        }
    }

    #[inline]
    pub fn get(&self, b: usize) -> (i64, u8) {
        let idx = b & (BELT_LEN - 1);
        (self.vals[idx], self.tags[idx])
    }

    /// Shift the 16-slot temporal belt by `drops.len()` slots and insert new drops at b0..bk.
    /// Uses Wasm 3.0 `i8x16_relaxed_swizzle` to shift the 16-byte tag metadata vector!
    pub fn commit_drops(&mut self, drops: &[BeltDrop]) {
        let k = drops.len();
        if k == 0 {
            return;
        }
        self.belt_shifts += 1;

        if k >= BELT_LEN {
            for i in 0..BELT_LEN {
                self.vals[i] = drops[i].val;
                self.tags[i] = drops[i].tag;
            }
            return;
        }

        for i in (k..BELT_LEN).rev() {
            self.vals[i] = self.vals[i - k];
        }

        // Shift 16-byte metadata tag vector via relaxed_swizzle + relaxed_laneselect
        let mut swz = [0i8; 16];
        for i in 0..16 {
            swz[i] = if i >= k { (i - k) as i8 } else { 0 };
        }
        let old_tags = unsafe { v128_load(self.tags.as_ptr() as *const v128) };
        let swz_idx = unsafe { v128_load(swz.as_ptr() as *const v128) };
        let shifted = i8x16_relaxed_swizzle(old_tags, swz_idx);
        let mask_keep = u8x16_ge(
            i8x16(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15),
            i8x16_splat(k as i8),
        );
        let blended = i8x16_relaxed_laneselect(shifted, i8x16_splat(BeltMeta::NONE.bits() as i8), mask_keep);
        unsafe { v128_store(self.tags.as_mut_ptr() as *mut v128, blended) };
        self.simd_belt_ops += 1;

        for (i, d) in drops.iter().enumerate() {
            self.vals[i] = d.val;
            self.tags[i] = d.tag;
        }
    }

    pub fn push_frame(&mut self, ret_pc: usize) {
        self.frames.push(SpillerFrame {
            saved_vals: self.vals,
            saved_tags: self.tags,
            ret_pc,
        });
    }

    pub fn pop_frame(&mut self, ret_drops: &[BeltDrop]) -> Option<usize> {
        let f = self.frames.pop()?;
        self.vals = f.saved_vals;
        self.tags = f.saved_tags;
        self.commit_drops(ret_drops);
        Some(f.ret_pc)
    }

    pub fn spill_slot(&mut self, b_idx: usize, slot: usize) {
        let s = slot & (SPILL_SLOTS - 1);
        let (v, t) = self.get(b_idx);
        self.spill_vals[s] = v;
        self.spill_tags[s] = t;
        self.spills += 1;
    }

    pub fn fill_slot(&mut self, slot: usize) -> BeltDrop {
        let s = slot & (SPILL_SLOTS - 1);
        self.fills += 1;
        BeltDrop {
            val: self.spill_vals[s],
            tag: self.spill_tags[s],
        }
    }

    pub fn read_scratch_i64(&self, off: usize) -> i64 {
        let a = off & (SCRATCH_SIZE - 8);
        i64::from_le_bytes(self.scratch[a..a + 8].try_into().unwrap())
    }

    pub fn write_scratch_i64(&mut self, off: usize, v: i64) {
        let a = off & (SCRATCH_SIZE - 8);
        self.scratch[a..a + 8].copy_from_slice(&v.to_le_bytes());
    }
}
