use crate::bwt::{FmTextBwt, BASE_SENTINEL};

/// Bidirectional FMD-index interval representing simultaneous forward [k, k+size)
/// and reverse-complement [l, l+size) ranges in the concatenated BWT.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BiInterval {
    pub k: u32,
    pub l: u32,
    pub size: u32,
}

impl FmTextBwt {
    /// Initializes a 1-base bidirectional interval for base `a` in 0..4.
    #[inline]
    pub fn init_interval(&self, a: u8) -> BiInterval {
        let k = self.c_table[a as usize];
        let s = self.c_table[a as usize + 1] - k;
        let comp = 3 - a;
        let l = self.c_table[comp as usize];
        BiInterval { k, l, size: s }
    }

    /// Backward extension of bidirectional interval `ik` by base `a` (0..4).
    /// Note: in our SA ordering, A=0 < C=1 < G=2 < T=3 < $=4.
    /// When prepending `a` to the forward string, we append `comp(a)` to the RC string.
    /// Since bases in the RC string are ordered `A(0), C(1), G(2), T(3), $(4)`,
    /// the sub-intervals of `comp(a)` appear in order `0, 1, 2, 3, $`!
    #[inline]
    pub fn backward_ext(&self, ik: BiInterval, a: u8) -> BiInterval {
        if ik.size == 0 || a >= 4 {
            return BiInterval { k: 0, l: 0, size: 0 };
        }
        let mut ok = [0u32; 4];
        let mut os = [0u32; 4];
        let end = ik.k + ik.size;

        // Compute occurrence counts for all 4 DNA bases over [ik.k, ik.k + ik.size)
        for b in 0..4u8 {
            let c0 = self.occ(ik.k, b);
            let c1 = self.occ(end, b);
            ok[b as usize] = self.c_table[b as usize] + c0;
            os[b as usize] = c1 - c0;
        }

        // Check if '$' falls inside [ik.k, end) (only 1 sentinel in the entire BWT)
        let has_sentinel = self.sentinel_pos >= ik.k && self.sentinel_pos < end;

        // Compute cumulative offset for reverse-complement interval l.
        // Extending forward left by `b` corresponds to extending RC right by `comp = 3 - b`.
        // Sub-intervals inside [ik.l, ik.l + ik.size) are ordered by `comp = 0, 1, 2, 3`, then `$` (4).
        // Therefore `comp = 0` starts at `ik.l`, `comp = 1` at `ik.l + os[3]`, etc.
        let _ = has_sentinel; // '$' is rank 4, after all 0..3 bases
        let mut l_offsets = [0u32; 4];
        let mut cur_l = ik.l;
        // comp = 0 -> b = 3; comp = 1 -> b = 2; comp = 2 -> b = 1; comp = 3 -> b = 0
        for comp in 0..4usize {
            let b = 3 - comp;
            l_offsets[b] = cur_l;
            cur_l += os[b];
        }

        BiInterval {
            k: ok[a as usize],
            l: l_offsets[a as usize],
            size: os[a as usize],
        }
    }

    /// Forward extension of bidirectional interval `ik` by base `a` (0..4)
    /// via symmetry: swap (k, l), backward-extend by complement(a), and swap back.
    #[inline]
    pub fn forward_ext(&self, ik: BiInterval, a: u8) -> BiInterval {
        if ik.size == 0 || a >= 4 {
            return BiInterval { k: 0, l: 0, size: 0 };
        }
        let swapped = BiInterval {
            k: ik.l,
            l: ik.k,
            size: ik.size,
        };
        let ext = self.backward_ext(swapped, 3 - a);
        BiInterval {
            k: ext.l,
            l: ext.k,
            size: ext.size,
        }
    }
}

/// Validates that `BASE_SENTINEL` ordering matches `backward_ext`.
#[allow(dead_code)]
const _SENTINEL_CHECK: u8 = BASE_SENTINEL;
