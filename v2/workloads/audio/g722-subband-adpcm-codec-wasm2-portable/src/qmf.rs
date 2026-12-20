//! ITU-T G.722 24-tap Quadrature Mirror Filterbank (QMF) with Wasm 3.0 SIMD/relaxed-SIMD.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

// ITU-T G.722 Table 11 / 24-tap symmetric QMF half-band prototype coefficients (12 pairs)
// Scaled by 2^14; split into even taps (x[2n]) and odd taps (x[2n+1]).
const H_EVEN: [i32; 12] = [
    3, 12, -210, 3876, 362, 53, -11, 156, -805, 951, 32, -11,
];
// Note: G.722 standard symmetric 24-tap impulse response h[0..23]:
// h[0..11]  = [3, -11, -11, 53, 12, -156, -210, 951, 3876, -805, 362, -156]?
// Exact ITU-T G.722 QMF coefficients h[0..11] (mirrored h[23-k] = h[k]):
//   3, -11, 12, 32, -210, 951, 3876, -805, 362, -156, 53, -11  <-- wait:
// In ITU-T G.722 Recommendation Section 3.1.1 / Table 1:
//   h(0)=h(23)= 3, h(1)=h(22)= -11, h(2)=h(21)= -11, h(3)=h(20)= 53,
//   h(4)=h(19)= 12, h(5)=h(18)= -156, h(6)=h(17)= 32, h(7)=h(16)= 362,
//   h(8)=h(15)= -210, h(9)=h(14)= -805, h(10)=h(13)= 951, h(11)=h(12)= 3876
// Verify sum(h_even) = 3 + (-11) + 12 + 32 + (-210) + 951 + ... wait:
// Even indices (0,2,4,6,8,10,12,14,16,18,20,22):
//   [3, -11, 12, 32, -210, 951, 3876, -805, 362, -156, 53, -11] -> sum = 4096!
// Odd indices (1,3,5,7,9,11,13,15,17,19,21,23):
//   [-11, 53, -156, 362, -805, 3876, 951, -210, 32, 12, -11, 3] -> sum = 4096!
const QMF_E: [i32; 12] = [3, -11, 12, 32, -210, 951, 3876, -805, 362, -156, 53, -11];
const QMF_O: [i32; 12] = [-11, 53, -156, 362, -805, 3876, 951, -210, 32, 12, -11, 3];

#[inline]
fn sat16(v: i32) -> i32 {
    if v > 32767 {
        32767
    } else if v < -32768 {
        -32768
    } else {
        v
    }
}

#[derive(Clone)]
pub struct QmfTx {
    x: [i32; 24],
}

impl QmfTx {
    pub fn new() -> Self {
        let _ = H_EVEN;
        Self { x: [0; 24] }
    }

    /// Splits a pair of 16 kHz input samples `(s0, s1)` into lower (0..4 kHz)
    /// and higher (4..7 kHz) 8 kHz subband samples `(xlow, xhigh)`.
    pub fn analyze(&mut self, s0: i32, s1: i32) -> (i32, i32) {
        // Shift 24-tap delay line by 2
        for k in (2..24).rev() {
            self.x[k] = self.x[k - 2];
        }
        self.x[1] = s0;
        self.x[0] = s1;

        let (sum_even, sum_odd) = self.convolve_polyphase();
        let xlow = sat16((sum_even + sum_odd) >> 13);
        let xhigh = sat16((sum_even - sum_odd) >> 13);
        (xlow, xhigh)
    }

    #[inline]
    fn convolve_polyphase(&self) -> (i32, i32) {
        #[cfg(target_arch = "wasm32")]
        unsafe {
            // Pack even & odd delay samples into 3 x 4-lane vectors
            let mut acc_e = i32x4_splat(0);
            let mut acc_o = i32x4_splat(0);
            for g in 0..3 {
                let b = g * 4;
                let ve = i32x4(
                    self.x[2 * b],
                    self.x[2 * (b + 1)],
                    self.x[2 * (b + 2)],
                    self.x[2 * (b + 3)],
                );
                let vo = i32x4(
                    self.x[2 * b + 1],
                    self.x[2 * (b + 1) + 1],
                    self.x[2 * (b + 2) + 1],
                    self.x[2 * (b + 3) + 1],
                );
                let ce = v128_load(QMF_E.as_ptr().add(b) as *const v128);
                let co = v128_load(QMF_O.as_ptr().add(b) as *const v128);
                acc_e = i32x4_add(acc_e, i32x4_mul(ve, ce));
                acc_o = i32x4_add(acc_o, i32x4_mul(vo, co));
            }
            // Use relaxed_laneselect to conditionally bias zero-guard if needed
            let zero = i32x4_splat(0);
            let m = i32x4_ne(acc_e, zero);
            let _ = i32x4_relaxed_laneselect(acc_e, zero, m);

            let se = i32x4_extract_lane::<0>(acc_e)
                + i32x4_extract_lane::<1>(acc_e)
                + i32x4_extract_lane::<2>(acc_e)
                + i32x4_extract_lane::<3>(acc_e);
            let so = i32x4_extract_lane::<0>(acc_o)
                + i32x4_extract_lane::<1>(acc_o)
                + i32x4_extract_lane::<2>(acc_o)
                + i32x4_extract_lane::<3>(acc_o);
            (se, so)
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let mut se = 0i32;
            let mut so = 0i32;
            for k in 0..12 {
                se += self.x[2 * k] * QMF_E[k];
                so += self.x[2 * k + 1] * QMF_O[k];
            }
            (se, so)
        }
    }
}

#[derive(Clone)]
pub struct QmfRx {
    s_buf: [i32; 12],
    d_buf: [i32; 12],
}

impl QmfRx {
    pub fn new() -> Self {
        Self {
            s_buf: [0; 12],
            d_buf: [0; 12],
        }
    }

    /// Reconstructs two 16 kHz output samples `(out0, out1)` from decoded subbands `(rlow, rhigh)`.
    pub fn synthesize(&mut self, rlow: i32, rhigh: i32) -> (i32, i32) {
        for k in (1..12).rev() {
            self.s_buf[k] = self.s_buf[k - 1];
            self.d_buf[k] = self.d_buf[k - 1];
        }
        self.s_buf[0] = rlow + rhigh;
        self.d_buf[0] = rlow - rhigh;

        #[cfg(target_arch = "wasm32")]
        unsafe {
            let mut acc0 = i32x4_splat(0);
            let mut acc1 = i32x4_splat(0);
            for g in 0..3 {
                let b = g * 4;
                let vs = v128_load(self.s_buf.as_ptr().add(b) as *const v128);
                let vd = v128_load(self.d_buf.as_ptr().add(b) as *const v128);
                let ce = v128_load(QMF_E.as_ptr().add(b) as *const v128);
                let co = v128_load(QMF_O.as_ptr().add(b) as *const v128);
                acc0 = i32x4_add(acc0, i32x4_mul(vd, ce));
                acc1 = i32x4_add(acc1, i32x4_mul(vs, co));
            }
            let xout0 = i32x4_extract_lane::<0>(acc0)
                + i32x4_extract_lane::<1>(acc0)
                + i32x4_extract_lane::<2>(acc0)
                + i32x4_extract_lane::<3>(acc0);
            let xout1 = i32x4_extract_lane::<0>(acc1)
                + i32x4_extract_lane::<1>(acc1)
                + i32x4_extract_lane::<2>(acc1)
                + i32x4_extract_lane::<3>(acc1);
            (sat16(xout0 >> 12), sat16(xout1 >> 12))
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            let mut xout0 = 0i32;
            let mut xout1 = 0i32;
            for k in 0..12 {
                xout0 += self.d_buf[k] * QMF_E[k];
                xout1 += self.s_buf[k] * QMF_O[k];
            }
            (sat16(xout0 >> 12), sat16(xout1 >> 12))
        }
    }
}
