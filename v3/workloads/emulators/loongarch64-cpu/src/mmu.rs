use core::arch::wasm32::*;
use crate::csr::CsrBank;

pub const RAM_SIZE: usize = 2 * 1024 * 1024;
pub const TLB_SIZE: usize = 32;

// LoongArch PTE bits
pub const PTE_V: u64     = 1 << 0;
pub const PTE_D: u64     = 1 << 1;
pub const PTE_PLV_SHIFT: u64 = 2; // bits [3:2]
pub const PTE_P: u64     = 1 << 7; // Present
pub const PTE_W: u64     = 1 << 8; // Writable

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccessKind {
    Fetch,
    Read,
    Write,
}

#[derive(Clone, Copy, Default)]
pub struct TlbEntry {
    pub vpn_tag: u64, // ((va >> 12) & 0xFFFF_FFFF) | (asid << 32)
    pub ppn: u64,
    pub plv: u64,
    pub writable: bool,
    pub valid: bool,
}

pub struct Mmu {
    // 32-entry TLB + parallel 32-bit tags stored for Relaxed-SIMD probe
    pub entries: [TlbEntry; TLB_SIZE],
    pub tags_lo: [i32; TLB_SIZE],
    pub next_victim: usize,
    pub tlb_hits: u64,
    pub tlb_misses: u64,
    pub page_walks: u64,
    pub simd_tlb_probes: u64,
}

impl Mmu {
    pub fn new() -> Self {
        Self {
            entries: [TlbEntry::default(); TLB_SIZE],
            tags_lo: [-1; TLB_SIZE],
            next_victim: 0,
            tlb_hits: 0,
            tlb_misses: 0,
            page_walks: 0,
            simd_tlb_probes: 0,
        }
    }

    pub fn flush_all(&mut self) {
        for i in 0..TLB_SIZE {
            self.entries[i].valid = false;
            self.tags_lo[i] = -1;
        }
    }

    #[inline]
    fn read_ram_u64(ram: &[u8], pa: u64) -> u64 {
        let a = (pa as usize) & (RAM_SIZE - 8);
        u64::from_le_bytes(ram[a..a + 8].try_into().unwrap())
    }

    /// Parallel Relaxed-SIMD 32-entry TLB tag scan (8 x i32x4 chunks)
    fn lookup_tlb_simd(&mut self, vpn_tag: u64) -> Option<usize> {
        let needle = i32x4_splat((vpn_tag & 0x7FFF_FFFF) as i32);
        let idx_base = i32x4(0, 1, 2, 3);
        let neg_one = i32x4_splat(-1);
        let four = i32x4_splat(4);

        let mut base = idx_base;
        for c in 0..8 {
            let v = unsafe { v128_load(self.tags_lo.as_ptr().add(c * 4) as *const v128) };
            let eq = i32x4_eq(v, needle);
            // Wasm 3.0 relaxed_laneselect with canonical all-0/all-(-1) mask
            let hit_lane = i32x4_relaxed_laneselect(base, neg_one, eq);
            self.simd_tlb_probes += 1;
            let mask = i32x4_bitmask(eq);
            if mask != 0 {
                let l = mask.trailing_zeros() as usize;
                let slot = match l {
                    0 => i32x4_extract_lane::<0>(hit_lane),
                    1 => i32x4_extract_lane::<1>(hit_lane),
                    2 => i32x4_extract_lane::<2>(hit_lane),
                    _ => i32x4_extract_lane::<3>(hit_lane),
                } as usize;
                if self.entries[slot].valid && self.entries[slot].vpn_tag == vpn_tag {
                    return Some(slot);
                }
            }
            base = i32x4_add(base, four);
        }
        None
    }

    /// Translate virtual address via CRMD.DA/PG + TLB + 4-level PGDL/PGDH hardware page walk.
    pub fn translate(
        &mut self,
        va: u64,
        kind: AccessKind,
        csr: &CsrBank,
        ram: &[u8],
    ) -> Result<u64, ()> {
        if !csr.paging_enabled() {
            // Direct address translation mode (DA=1, PG=0)
            return Ok(va & ((RAM_SIZE as u64) - 1));
        }

        // Direct Mapping Window (DMW0/DMW1 kernel high alias 0x9000_0000_xxxx_xxxx)
        if (va >> 44) == 0x9000_0 {
            return Ok(va & ((RAM_SIZE as u64) - 1));
        }

        let asid = csr.asid & 0x3FF;
        let vpn = va >> 12;
        let vpn_tag = (vpn & 0x000F_FFFF_FFFF_FFFF) | (asid << 48);
        let cur_plv = csr.plv();

        if let Some(slot) = self.lookup_tlb_simd(vpn_tag) {
            let e = self.entries[slot];
            if cur_plv > e.plv || (kind == AccessKind::Write && !e.writable) {
                return Err(());
            }
            self.tlb_hits += 1;
            return Ok(((e.ppn << 12) | (va & 0xFFF)) & ((RAM_SIZE as u64) - 1));
        }

        self.tlb_misses += 1;
        self.page_walks += 1;

        // 4-level page walk: select PGDH (VA[63]==1) or PGDL (VA[63]==0)
        let mut dir_pa = if (va >> 63) != 0 { csr.pgdh } else { csr.pgdl };
        if dir_pa == 0 {
            return Err(());
        }

        // Levels: 3 (bits 39..47), 2 (30..38), 1 (21..29), 0 (12..20)
        let shifts = [39u32, 30u32, 21u32, 12u32];
        let mut leaf_pte = 0u64;
        for (lvl, sh) in shifts.iter().enumerate() {
            let idx = (va >> *sh) & 0x1FF;
            let entry_pa = (dir_pa & !0xFFF) + idx * 8;
            let entry = Self::read_ram_u64(ram, entry_pa);
            if lvl < 3 {
                if entry == 0 {
                    return Err(());
                }
                dir_pa = entry & !0xFFF;
            } else {
                leaf_pte = entry;
            }
        }

        if (leaf_pte & PTE_V) == 0 || (leaf_pte & PTE_P) == 0 {
            return Err(());
        }
        let pte_plv = (leaf_pte >> PTE_PLV_SHIFT) & 3;
        let writable = (leaf_pte & PTE_W) != 0 && (leaf_pte & PTE_D) != 0;
        if cur_plv > pte_plv || (kind == AccessKind::Write && !writable) {
            return Err(());
        }

        let ppn = (leaf_pte >> 12) & 0x0FFF_FFFF;
        let slot = self.next_victim;
        self.next_victim = (self.next_victim + 1) & (TLB_SIZE - 1);
        self.entries[slot] = TlbEntry {
            vpn_tag,
            ppn,
            plv: pte_plv,
            writable,
            valid: true,
        };
        self.tags_lo[slot] = (vpn_tag & 0x7FFF_FFFF) as i32;

        Ok(((ppn << 12) | (va & 0xFFF)) & ((RAM_SIZE as u64) - 1))
    }
}
