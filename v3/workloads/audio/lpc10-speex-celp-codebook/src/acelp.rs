//! Algebraic ACELP 4-track sparse fixed-codebook search using `smallvec`,
//! Wasm 3.0 `memory64` correlation tables, `tail-call`, and `branch-hinting`.

use crate::lpc::SUBFRAME_LEN;
use crate::perceptual::dot_rsimd;
use smallvec::SmallVec;

#[link(wasm_import_module = "env")]
extern "C" {
    fn celp_m64_reset();
    fn celp_m64_upload_subframe(phi32: *const f32, d32: *const f32);
    fn celp_m64_search_track3(
        m0: i32,
        s0: f32,
        m1: i32,
        s1: f32,
        m2: i32,
        s2: f32,
        c3: f32,
        e3: f32,
        best_num2: f32,
        best_den: f32,
    ) -> i32;
}

pub fn reset_acelp_arena() {
    unsafe { celp_m64_reset() };
}

#[derive(Clone, Copy)]
pub struct AcelpCode {
    pub pos: [u8; 4],
    pub sign: [i8; 4],
    pub gain: f32,
    pub q_gain_idx: u8,
}

/// Searches 4 interleaved algebraic tracks:
///   T0: 0,4,...,36 | T1: 1,5,...,37 | T2: 2,6,...,38 | T3: 3,7,...,39
/// Pre-filters top candidate positions per track with `smallvec`, uploads Phi & d
/// into Wasm 3.0 `memory64`, and drives the tail-recursive branch-hinted Track 3
/// search `celp_m64_search_track3`.
pub fn search_acelp_4pulses(
    phi: &[f32; SUBFRAME_LEN * SUBFRAME_LEN],
    d: &[f32; SUBFRAME_LEN],
    h: &[f32; SUBFRAME_LEN],
    target2: &[f32; SUBFRAME_LEN],
) -> (AcelpCode, [f32; SUBFRAME_LEN]) {
    unsafe {
        celp_m64_upload_subframe(phi.as_ptr(), d.as_ptr());
    }

    // Select top-5 candidate pulse slots on Tracks 0, 1, 2 by |d[m]| / sqrt(Phi[m,m])
    let mut tracks: [SmallVec<[usize; 6]>; 3] = [SmallVec::new(), SmallVec::new(), SmallVec::new()];
    for t in 0..3 {
        let mut cands: [(usize, f32); 10] = [(0, 0.0); 10];
        for idx in 0..10 {
            let m = idx * 4 + t;
            let diag = phi[m * SUBFRAME_LEN + m].max(1e-5);
            let score = (d[m] * d[m]) / diag;
            cands[idx] = (m, score);
        }
        // Partial selection sort for top 5
        for i in 0..5 {
            let mut best = i;
            for j in (i + 1)..10 {
                if cands[j].1 > cands[best].1 {
                    best = j;
                }
            }
            cands.swap(i, best);
            tracks[t].push(cands[i].0);
        }
    }

    let mut best_num2 = -1.0f32;
    let mut best_den = 1.0f32;
    let mut best_pos = [0usize, 1, 2, 3];
    let mut best_sgn = [1.0f32; 4];

    for &m0 in &tracks[0] {
        let s0 = if d[m0] >= 0.0 { 1.0f32 } else { -1.0f32 };
        let c1 = s0 * d[m0];
        let e1 = phi[m0 * SUBFRAME_LEN + m0];

        for &m1 in &tracks[1] {
            let s1 = if d[m1] >= 0.0 { 1.0f32 } else { -1.0f32 };
            let c2 = c1 + s1 * d[m1];
            let e2 = e1 + phi[m1 * SUBFRAME_LEN + m1]
                + 2.0 * s0 * s1 * phi[m0 * SUBFRAME_LEN + m1];

            for &m2 in &tracks[2] {
                let s2 = if d[m2] >= 0.0 { 1.0f32 } else { -1.0f32 };
                let c3 = c2 + s2 * d[m2];
                let e3 = e2
                    + phi[m2 * SUBFRAME_LEN + m2]
                    + 2.0 * s2 * (s0 * phi[m0 * SUBFRAME_LEN + m2] + s1 * phi[m1 * SUBFRAME_LEN + m2]);

                // Tail-recursive branch-hinted scan over all 10 positions of Track 3 inside memory64
                let hit = unsafe {
                    celp_m64_search_track3(
                        m0 as i32,
                        s0,
                        m1 as i32,
                        s1,
                        m2 as i32,
                        s2,
                        c3,
                        e3,
                        best_num2,
                        best_den,
                    )
                };

                if hit >= 0 {
                    let m3 = hit as usize;
                    let s3 = if d[m3] >= 0.0 { 1.0f32 } else { -1.0f32 };
                    let c4 = c3 + s3 * d[m3];
                    let e4 = (e3
                        + phi[m3 * SUBFRAME_LEN + m3]
                        + 2.0
                            * s3
                            * (s0 * phi[m0 * SUBFRAME_LEN + m3]
                                + s1 * phi[m1 * SUBFRAME_LEN + m3]
                                + s2 * phi[m2 * SUBFRAME_LEN + m3]))
                        .max(1e-6);
                    best_num2 = c4 * c4;
                    best_den = e4;
                    best_pos = [m0, m1, m2, m3];
                    best_sgn = [s0, s1, s2, s3];
                }
            }
        }
    }

    // Build sparse algebraic pulse vector c[0..40] & convolve y_f = c * h
    let mut c_exc = [0.0f32; SUBFRAME_LEN];
    for r in 0..4 {
        c_exc[best_pos[r]] += best_sgn[r];
    }

    let mut y_f = [0.0f32; SUBFRAME_LEN];
    for n in 0..SUBFRAME_LEN {
        let mut acc = 0.0f32;
        for r in 0..4 {
            let m = best_pos[r];
            if n >= m {
                acc += best_sgn[r] * h[n - m];
            }
        }
        y_f[n] = acc;
    }

    let xy = dot_rsimd(target2, &y_f);
    let yy = dot_rsimd(&y_f, &y_f) + 1e-4;
    let raw_gc = (xy / yy).clamp(0.0, 2048.0);

    // Log-companded 5-bit fixed codebook gain quantization
    let norm = (raw_gc / 2048.0).clamp(0.0, 1.0);
    let q_idx = ((norm * 31.0 + 0.5) as i32).clamp(0, 31) as u8;
    let q_gc = (q_idx as f32 / 31.0) * 2048.0;

    let code = AcelpCode {
        pos: [
            (best_pos[0] / 4) as u8,
            (best_pos[1] / 4) as u8,
            (best_pos[2] / 4) as u8,
            (best_pos[3] / 4) as u8,
        ],
        sign: [
            best_sgn[0] as i8,
            best_sgn[1] as i8,
            best_sgn[2] as i8,
            best_sgn[3] as i8,
        ],
        gain: q_gc,
        q_gain_idx: q_idx,
    };
    (code, c_exc)
}
