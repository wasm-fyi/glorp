use core::arch::wasm32::*;

pub const DIM: usize = 16;

#[repr(C, align(16))]
#[derive(Clone, Copy, Debug)]
pub struct Mbr16 {
    pub lo: [f32; DIM],
    pub hi: [f32; DIM],
}

impl Mbr16 {
    pub fn empty() -> Self {
        Self {
            lo: [f32::INFINITY; DIM],
            hi: [f32::NEG_INFINITY; DIM],
        }
    }

    pub fn from_point(p: &[f32; DIM]) -> Self {
        Self { lo: *p, hi: *p }
    }

    pub fn from_bounds(lo: [f32; DIM], hi: [f32; DIM]) -> Self {
        Self { lo, hi }
    }

    #[inline]
    pub fn union(&self, other: &Self) -> Self {
        let mut out = *self;
        unsafe {
            for k in (0..DIM).step_by(4) {
                let a_lo = v128_load(self.lo.as_ptr().add(k) as *const v128);
                let b_lo = v128_load(other.lo.as_ptr().add(k) as *const v128);
                let a_hi = v128_load(self.hi.as_ptr().add(k) as *const v128);
                let b_hi = v128_load(other.hi.as_ptr().add(k) as *const v128);
                // Strict all-0 / all-1 masks for deterministic relaxed laneselect
                let m_lo = f32x4_lt(a_lo, b_lo);
                let m_hi = f32x4_gt(a_hi, b_hi);
                let u_lo = i32x4_relaxed_laneselect(a_lo, b_lo, m_lo);
                let u_hi = i32x4_relaxed_laneselect(a_hi, b_hi, m_hi);
                v128_store(out.lo.as_mut_ptr().add(k) as *mut v128, u_lo);
                v128_store(out.hi.as_mut_ptr().add(k) as *mut v128, u_hi);
            }
        }
        out
    }

    #[inline]
    pub fn union_in_place(&mut self, other: &Self) {
        *self = self.union(other);
    }

    #[inline]
    pub fn intersects(&self, other: &Self) -> bool {
        unsafe {
            for k in (0..DIM).step_by(4) {
                let a_lo = v128_load(self.lo.as_ptr().add(k) as *const v128);
                let a_hi = v128_load(self.hi.as_ptr().add(k) as *const v128);
                let b_lo = v128_load(other.lo.as_ptr().add(k) as *const v128);
                let b_hi = v128_load(other.hi.as_ptr().add(k) as *const v128);
                // Disjoint if a_hi < b_lo or b_hi < a_lo in any lane
                let dis1 = f32x4_lt(a_hi, b_lo);
                let dis2 = f32x4_lt(b_hi, a_lo);
                if v128_any_true(v128_or(dis1, dis2)) {
                    return false;
                }
            }
        }
        true
    }

    /// Computes normalized 16D volume (using product of (extent + eps) clamped safely).
    #[inline]
    pub fn volume(&self) -> f64 {
        let mut prod = 1.0f64;
        for d in 0..DIM {
            let ext = (self.hi[d] - self.lo[d]) as f64;
            if ext < 0.0 {
                return 0.0;
            }
            prod *= ext + 1e-4;
        }
        prod
    }

    /// Computes 16D overlap volume between two MBRs.
    #[inline]
    pub fn overlap_volume(&self, other: &Self) -> f64 {
        if !self.intersects(other) {
            return 0.0;
        }
        let mut prod = 1.0f64;
        for d in 0..DIM {
            let lo = if self.lo[d] > other.lo[d] { self.lo[d] } else { other.lo[d] };
            let hi = if self.hi[d] < other.hi[d] { self.hi[d] } else { other.hi[d] };
            if hi < lo {
                return 0.0;
            }
            prod *= ((hi - lo) as f64) + 1e-4;
        }
        prod
    }

    /// Sum of edge lengths across all 16 dimensions.
    #[inline]
    pub fn margin(&self) -> f32 {
        let mut acc = 0.0f32;
        unsafe {
            let mut vsum = f32x4_splat(0.0);
            for k in (0..DIM).step_by(4) {
                let lo = v128_load(self.lo.as_ptr().add(k) as *const v128);
                let hi = v128_load(self.hi.as_ptr().add(k) as *const v128);
                vsum = f32x4_add(vsum, f32x4_sub(hi, lo));
            }
            acc += f32x4_extract_lane::<0>(vsum)
                + f32x4_extract_lane::<1>(vsum)
                + f32x4_extract_lane::<2>(vsum)
                + f32x4_extract_lane::<3>(vsum);
        }
        acc
    }

    /// Squared Euclidean MINDIST from query point `q` to this MBR using SIMD128 + relaxed laneselect.
    #[inline]
    pub fn mindist_sq(&self, q: &[f32; DIM]) -> f32 {
        unsafe {
            let mut sum_v = f32x4_splat(0.0);
            for k in (0..DIM).step_by(4) {
                let pq = v128_load(q.as_ptr().add(k) as *const v128);
                let lo = v128_load(self.lo.as_ptr().add(k) as *const v128);
                let hi = v128_load(self.hi.as_ptr().add(k) as *const v128);
                // Clamp pq into [lo, hi] via relaxed laneselect on comparison masks
                let lt_lo = f32x4_lt(pq, lo);
                let gt_hi = f32x4_gt(pq, hi);
                let c1 = i32x4_relaxed_laneselect(lo, pq, lt_lo);
                let clamped = i32x4_relaxed_laneselect(hi, c1, gt_hi);
                let diff = f32x4_sub(pq, clamped);
                sum_v = f32x4_add(sum_v, f32x4_mul(diff, diff));
            }
            f32x4_extract_lane::<0>(sum_v)
                + f32x4_extract_lane::<1>(sum_v)
                + f32x4_extract_lane::<2>(sum_v)
                + f32x4_extract_lane::<3>(sum_v)
        }
    }

    /// Coarse quantized signature mixed via relaxed swizzle for fast digest verification.
    pub fn quantized_digest(&self) -> u32 {
        let mut bytes = [0u8; 16];
        for d in 0..DIM {
            let mid = ((self.lo[d] + self.hi[d]) * 0.5).clamp(0.0, 255.0);
            bytes[d] = mid as u8;
        }
        unsafe {
            let lut = i8x16(17, 31, 47, 61, 73, 89, 101, 113, 19, 37, 53, 67, 79, 97, 107, 127);
            let idx_mask = u8x16_splat(0x0F);
            let v = v128_load(bytes.as_ptr() as *const v128);
            let sw = i8x16_relaxed_swizzle(lut, v128_and(v, idx_mask));
            let lo = i8x16_add(v, sw);
            let prod = i32x4_relaxed_dot_i8x16_i7x16_add(lo, lut, i32x4_splat(0));
            (i32x4_extract_lane::<0>(prod)
                ^ i32x4_extract_lane::<1>(prod)
                ^ i32x4_extract_lane::<2>(prod)
                ^ i32x4_extract_lane::<3>(prod)) as u32
        }
    }
}
