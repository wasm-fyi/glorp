use bitflags::bitflags;

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

pub const NUM_SOURCES: usize = 32;
pub const NUM_CONTEXTS: usize = 4;

bitflags! {
    #[derive(Clone, Copy, Debug, PartialEq, Eq)]
    pub struct IrqFlags: u32 {
        const MEIP = 1 << 11;
        const SEIP = 1 << 9;
        const MTIP = 1 << 7;
        const MSIP = 1 << 3;
    }
}

#[repr(align(16))]
pub struct Plic {
    /// Source priorities [0..31]; source 0 is hardwired 0.
    pub priority: [u32; NUM_SOURCES],
    /// Pending interrupts bitmask (bit i = source i).
    pub pending: u32,
    /// Gateway in-service bitmask (prevents re-latching level IRQs until complete).
    pub in_service: u32,
    /// Per-context enable bitmasks.
    pub enable: [u32; NUM_CONTEXTS],
    /// Per-context priority threshold (0..7).
    pub threshold: [u32; NUM_CONTEXTS],
    /// Per-context claimed bitmask.
    pub claimed: [u32; NUM_CONTEXTS],
    /// Statistics counters.
    pub total_claims: u32,
    pub total_completes: u32,
}

impl Plic {
    pub const fn new() -> Self {
        Self {
            priority: [0; NUM_SOURCES],
            pending: 0,
            in_service: 0,
            enable: [0; NUM_CONTEXTS],
            threshold: [0; NUM_CONTEXTS],
            claimed: [0; NUM_CONTEXTS],
            total_claims: 0,
            total_completes: 0,
        }
    }

    pub fn reset(&mut self) {
        self.priority = [0; NUM_SOURCES];
        self.pending = 0;
        self.in_service = 0;
        self.enable = [0; NUM_CONTEXTS];
        self.threshold = [0; NUM_CONTEXTS];
        self.claimed = [0; NUM_CONTEXTS];
        self.total_claims = 0;
        self.total_completes = 0;
    }

    /// Set priority for source `id` (1..31), clamped to 3-bit priority 0..7.
    #[inline]
    pub fn set_priority(&mut self, id: u32, prio: u32) {
        if id >= 1 && (id as usize) < NUM_SOURCES {
            self.priority[id as usize] = prio & 7;
        }
    }

    /// Raise an interrupt source through the PLIC gateway.
    #[inline]
    pub fn raise_irq(&mut self, id: u32) {
        if id >= 1 && (id as usize) < NUM_SOURCES {
            let bit = 1u32 << id;
            if (self.in_service & bit) == 0 {
                self.pending |= bit;
            }
        }
    }

    /// Evaluate highest-priority pending+enabled source exceeding threshold for `ctx`.
    /// Ties are broken in favor of the lowest source ID (standard RISC-V PLIC spec).
    #[cfg(target_arch = "wasm32")]
    pub fn highest_pending(&self, ctx: usize) -> (u32, u32) {
        if ctx >= NUM_CONTEXTS {
            return (0, 0);
        }
        let active_mask = self.pending & self.enable[ctx] & !1u32;
        if active_mask == 0 {
            return (0, 0);
        }

        let thresh = self.threshold[ctx];
        let thresh_v = u32x4_splat(thresh);
        let mut max_v = u32x4_splat(0);

        // First pass: SIMD scan over 8 chunks of 4 priorities to find max priority > threshold.
        for chunk in 0..8 {
            let base = chunk * 4;
            let mask_bits = (active_mask >> base) & 0xF;
            if mask_bits == 0 {
                continue;
            }
            let lane_mask = u32x4(
                if (mask_bits & 1) != 0 { u32::MAX } else { 0 },
                if (mask_bits & 2) != 0 { u32::MAX } else { 0 },
                if (mask_bits & 4) != 0 { u32::MAX } else { 0 },
                if (mask_bits & 8) != 0 { u32::MAX } else { 0 },
            );
            let p = unsafe { v128_load(self.priority.as_ptr().add(base) as *const v128) };
            let gt = u32x4_gt(p, thresh_v);
            let gated = v128_and(p, v128_and(lane_mask, gt));
            max_v = u32x4_max(max_v, gated);
        }

        let m0 = u32x4_extract_lane::<0>(max_v);
        let m1 = u32x4_extract_lane::<1>(max_v);
        let m2 = u32x4_extract_lane::<2>(max_v);
        let m3 = u32x4_extract_lane::<3>(max_v);
        let best_prio = m0.max(m1).max(m2).max(m3);
        if best_prio <= thresh {
            return (0, 0);
        }

        // Second pass: lowest ID matching best_prio.
        let mut rem = active_mask;
        while rem != 0 {
            let id = rem.trailing_zeros();
            if self.priority[id as usize] == best_prio {
                return (id, best_prio);
            }
            rem &= rem - 1;
        }
        (0, 0)
    }

    #[cfg(not(target_arch = "wasm32"))]
    pub fn highest_pending(&self, ctx: usize) -> (u32, u32) {
        if ctx >= NUM_CONTEXTS {
            return (0, 0);
        }
        let active_mask = self.pending & self.enable[ctx] & !1u32;
        let thresh = self.threshold[ctx];
        let mut best_id = 0u32;
        let mut best_prio = thresh;
        let mut rem = active_mask;
        while rem != 0 {
            let id = rem.trailing_zeros();
            let p = self.priority[id as usize];
            if p > best_prio {
                best_prio = p;
                best_id = id;
            }
            rem &= rem - 1;
        }
        (best_id, if best_id != 0 { best_prio } else { 0 })
    }

    #[inline]
    pub fn is_eip_asserted(&self, ctx: usize) -> bool {
        self.highest_pending(ctx).0 != 0
    }

    /// Atomic claim: returns winning source ID, clears pending bit, sets gateway in_service & claimed[ctx].
    pub fn claim(&mut self, ctx: usize) -> u32 {
        let (id, _) = self.highest_pending(ctx);
        if id != 0 {
            let bit = 1u32 << id;
            self.pending &= !bit;
            self.in_service |= bit;
            self.claimed[ctx] |= bit;
            self.total_claims += 1;
        }
        id
    }

    /// Complete: clears claimed[ctx] and gateway in_service if the context actually holds this IRQ.
    pub fn complete(&mut self, ctx: usize, id: u32) -> bool {
        if ctx >= NUM_CONTEXTS || id == 0 || (id as usize) >= NUM_SOURCES {
            return false;
        }
        let bit = 1u32 << id;
        if (self.claimed[ctx] & bit) == 0 {
            return false;
        }
        self.claimed[ctx] &= !bit;
        self.in_service &= !bit;
        self.total_completes += 1;
        true
    }

    /// Memory-mapped PLIC register write (32-bit aligned).
    pub fn write_mmio(&mut self, offset: u32, val: u32) {
        if offset >= 0x000004 && offset < 0x000080 {
            let id = offset >> 2;
            self.set_priority(id, val);
        } else if offset >= 0x002000 && offset < 0x002200 {
            let ctx = ((offset - 0x002000) >> 7) as usize;
            if ctx < NUM_CONTEXTS && (offset & 0x7F) == 0 {
                self.enable[ctx] = val & !1u32;
            }
        } else if offset >= 0x200000 && offset < 0x204000 {
            let ctx = ((offset - 0x200000) >> 12) as usize;
            let reg = offset & 0xFFF;
            if ctx < NUM_CONTEXTS {
                if reg == 0x000 {
                    self.threshold[ctx] = val & 7;
                } else if reg == 0x004 {
                    self.complete(ctx, val);
                }
            }
        }
    }

    /// Memory-mapped PLIC register read (32-bit aligned).
    pub fn read_mmio(&mut self, offset: u32) -> u32 {
        if offset >= 0x000004 && offset < 0x000080 {
            let id = (offset >> 2) as usize;
            return self.priority[id];
        } else if offset == 0x001000 {
            return self.pending;
        } else if offset >= 0x002000 && offset < 0x002200 {
            let ctx = ((offset - 0x002000) >> 7) as usize;
            if ctx < NUM_CONTEXTS && (offset & 0x7F) == 0 {
                return self.enable[ctx];
            }
        } else if offset >= 0x200000 && offset < 0x204000 {
            let ctx = ((offset - 0x200000) >> 12) as usize;
            let reg = offset & 0xFFF;
            if ctx < NUM_CONTEXTS {
                if reg == 0x000 {
                    return self.threshold[ctx];
                } else if reg == 0x004 {
                    return self.claim(ctx);
                }
            }
        }
        0
    }
}
