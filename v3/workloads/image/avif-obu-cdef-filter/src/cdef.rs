#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// AV1 8-direction offsets (dy, dx) for primary taps k=1,2 (directions 0..7)
pub const CDEF_DIRECTIONS: [[(i32, i32); 2]; 8] = [
    [(-1, 1), (-2, 2)],   // dir 0: 45 deg
    [(0, 1), (-1, 2)],    // dir 1: 22.5 deg
    [(0, 1), (0, 2)],     // dir 2: 0 deg (horizontal)
    [(0, 1), (1, 2)],     // dir 3: -22.5 deg
    [(1, 1), (2, 2)],     // dir 4: -45 deg
    [(1, 0), (2, 1)],     // dir 5: -67.5 deg
    [(1, 0), (2, 0)],     // dir 6: 90 deg (vertical)
    [(1, 0), (2, -1)],    // dir 7: 67.5 deg
];

/// AV1 CDEF 8-direction search on an 8x8 block (returns `(best_dir, dir_variance)`).
pub fn cdef_find_dir(plane: &[u8], stride: usize, bx: usize, by: usize) -> (usize, i32) {
    let mut partial = [[0i32; 15]; 8];

    for i in 0..8usize {
        for j in 0..8usize {
            let x = plane[(by + i) * stride + (bx + j)] as i32 - 128;
            let iu = i;
            let ju = j;
            partial[0][iu + ju] += x;
            partial[1][iu + (ju >> 1)] += x;
            partial[2][iu] += x;
            partial[3][3 + iu - (ju >> 1)] += x;
            partial[4][7 + iu - ju] += x;
            partial[5][3 - (iu >> 1) + ju] += x;
            partial[6][ju] += x;
            partial[7][(iu >> 1) + ju] += x;
        }
    }

    const DIV_TABLE: [[i32; 15]; 8] = [
        [840, 420, 280, 210, 168, 140, 120, 105, 120, 140, 168, 210, 280, 420, 840],
        [420, 420, 210, 210, 140, 140, 105, 105, 140, 140, 210, 210, 420, 420, 0],
        [105, 105, 105, 105, 105, 105, 105, 105, 0, 0, 0, 0, 0, 0, 0],
        [420, 420, 210, 210, 140, 140, 105, 105, 140, 140, 210, 210, 420, 420, 0],
        [840, 420, 280, 210, 168, 140, 120, 105, 120, 140, 168, 210, 280, 420, 840],
        [420, 420, 210, 210, 140, 140, 105, 105, 140, 140, 210, 210, 420, 420, 0],
        [105, 105, 105, 105, 105, 105, 105, 105, 0, 0, 0, 0, 0, 0, 0],
        [420, 420, 210, 210, 140, 140, 105, 105, 140, 140, 210, 210, 420, 420, 0],
    ];

    let mut cost = [0i64; 8];
    for d in 0..8 {
        let mut s = 0i64;
        for k in 0..15 {
            let p = partial[d][k] as i64;
            let w = DIV_TABLE[d][k] as i64;
            if w != 0 {
                s += p * p * w;
            }
        }
        cost[d] = s;
    }

    let mut best_dir = 0usize;
    let mut best_cost = cost[0];
    for d in 1..8 {
        if cost[d] > best_cost {
            best_cost = cost[d];
            best_dir = d;
        }
    }
    let ortho = (best_dir + 4) & 7;
    let var = ((best_cost - cost[ortho]) >> 10) as i32;
    (best_dir, var)
}

/// Branchless Wasm 3.0 relaxed-SIMD CDEF constrain across 4 diffs simultaneously:
/// `constrain(d) = sign(d) * max(0, min(|d|, strength - (|d| >> shift)))`
#[inline]
fn constrain_x4(diffs: [i32; 4], strength: i32, damping: i32) -> [i32; 4] {
    if strength == 0 {
        return [0; 4];
    }
    let shift = (damping - (31 - strength.leading_zeros() as i32)).max(0);
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let vd = v128_load(diffs.as_ptr() as *const v128);
        let zero = i32x4_splat(0);
        let vstr = i32x4_splat(strength);
        let ad = i32x4_abs(vd);
        let reduced = i32x4_sub(vstr, i32x4_shr(ad, shift as u32));
        let mag = i32x4_max(zero, i32x4_min(ad, reduced));
        let neg_mag = i32x4_neg(mag);
        let is_neg = i32x4_lt(vd, zero);
        // Wasm 3.0 relaxed-SIMD laneselect with all-0/all-1 mask
        let out = i32x4_relaxed_laneselect(neg_mag, mag, is_neg);
        let mut res = [0i32; 4];
        v128_store(res.as_mut_ptr() as *mut v128, out);
        res
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut res = [0i32; 4];
        for i in 0..4 {
            let d = diffs[i];
            let ad = d.abs();
            let v = (strength - (ad >> shift)).min(ad).max(0);
            res[i] = if d < 0 { -v } else { v };
        }
        res
    }
}

#[inline]
fn sample_clamped(plane: &[u8], w: usize, h: usize, x: i32, y: i32) -> i32 {
    let cx = x.clamp(0, (w - 1) as i32) as usize;
    let cy = y.clamp(0, (h - 1) as i32) as usize;
    plane[cy * w + cx] as i32
}

pub fn apply_cdef_plane(
    src: &[u8],
    w: usize,
    h: usize,
    pri_strengths: &[u8; 8],
    sec_strengths: &[u8; 8],
    damping: u8,
) -> (Vec<u8>, [u32; 8]) {
    let mut dst = src.to_vec();
    let mut dir_hist = [0u32; 8];
    const PRI_TAPS: [i32; 2] = [4, 2];
    const SEC_TAPS: [i32; 2] = [2, 1];

    for by in (0..h).step_by(8) {
        for bx in (0..w).step_by(8) {
            let (dir, var) = cdef_find_dir(src, w, bx, by);
            dir_hist[dir] += 1;

            let preset = ((bx / 16) + (by / 16)) & 3;
            let base_pri = pri_strengths[preset] as i32;
            let pri_str = if var > 16 { base_pri } else { (base_pri >> 1).max(4) };
            let sec_str = sec_strengths[preset] as i32;
            let damp = damping as i32;

            let dir_s1 = (dir + 2) & 7;
            let dir_s2 = (dir + 6) & 7;

            for y in 0..8usize {
                for x in 0..8usize {
                    let gx = (bx + x) as i32;
                    let gy = (by + y) as i32;
                    let center = src[(by + y) * w + (bx + x)] as i32;
                    let mut sum = 0i32;
                    let mut max_p = center;
                    let mut min_p = center;

                    for k in 0..2usize {
                        let (pdy, pdx) = CDEF_DIRECTIONS[dir][k];
                        let (s1dy, s1dx) = CDEF_DIRECTIONS[dir_s1][k];
                        let (s2dy, s2dx) = CDEF_DIRECTIONS[dir_s2][k];

                        let p0 = sample_clamped(src, w, h, gx + pdx, gy + pdy);
                        let p1 = sample_clamped(src, w, h, gx - pdx, gy - pdy);
                        let s0 = sample_clamped(src, w, h, gx + s1dx, gy + s1dy);
                        let s1 = sample_clamped(src, w, h, gx - s1dx, gy - s1dy);
                        let s2 = sample_clamped(src, w, h, gx + s2dx, gy + s2dy);
                        let s3 = sample_clamped(src, w, h, gx - s2dx, gy - s2dy);

                        max_p = max_p.max(p0).max(p1).max(s0).max(s1).max(s2).max(s3);
                        min_p = min_p.min(p0).min(p1).min(s0).min(s1).min(s2).min(s3);

                        let cp = constrain_x4([p0 - center, p1 - center, 0, 0], pri_str, damp);
                        let cs = constrain_x4([s0 - center, s1 - center, s2 - center, s3 - center], sec_str, damp);

                        sum += PRI_TAPS[k] * (cp[0] + cp[1]);
                        sum += SEC_TAPS[k] * (cs[0] + cs[1] + cs[2] + cs[3]);
                    }

                    let bias = if sum < 0 { 7 } else { 8 };
                    let filtered = (center + ((sum + bias) >> 4)).clamp(min_p, max_p);
                    dst[(by + y) * w + (bx + x)] = filtered as u8;
                }
            }
        }
    }

    (dst, dir_hist)
}
