use core::arch::wasm32::*;
use nalgebra::SVector;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

use crate::dataset::STATE_DIM;

pub const TIME_EMB_DIM: usize = 4;
pub const IN_DIM: usize = STATE_DIM + TIME_EMB_DIM; // 8
pub const HID_DIM: usize = 24;
pub const PARAM_COUNT: usize =
    HID_DIM * IN_DIM + HID_DIM + HID_DIM * HID_DIM + HID_DIM + STATE_DIM * HID_DIM + STATE_DIM;

#[derive(Clone)]
pub struct VectorFieldParams {
    pub data: Vec<f32>,
}

impl VectorFieldParams {
    pub fn zeros() -> Self {
        Self {
            data: vec![0.0f32; PARAM_COUNT],
        }
    }

    pub fn init_xavier(seed: u64) -> Self {
        let mut rng = ChaCha8Rng::seed_from_u64(seed);
        let mut p = Self::zeros();

        let mut fill = |offset: usize, rows: usize, cols: usize, scale: f32| {
            for r in 0..rows {
                for c in 0..cols {
                    let u = ((rng.next_u64() >> 40) as f32) / 16777216.0 - 0.5;
                    p.data[offset + r * cols + c] = u * 2.0 * scale;
                }
            }
        };

        let w1_off = 0;
        let b1_off = w1_off + HID_DIM * IN_DIM;
        let w2_off = b1_off + HID_DIM;
        let b2_off = w2_off + HID_DIM * HID_DIM;
        let w3_off = b2_off + HID_DIM;
        let b3_off = w3_off + STATE_DIM * HID_DIM;

        fill(w1_off, HID_DIM, IN_DIM, libm::sqrtf(1.0 / (IN_DIM as f32)));
        fill(w2_off, HID_DIM, HID_DIM, libm::sqrtf(1.0 / (HID_DIM as f32)));
        fill(w3_off, STATE_DIM, HID_DIM, 0.35 * libm::sqrtf(1.0 / (HID_DIM as f32)));
        let _ = (b1_off, b2_off, b3_off);
        p
    }

    #[inline]
    pub fn slices(&self) -> (&[f32], &[f32], &[f32], &[f32], &[f32], &[f32]) {
        let o1 = HID_DIM * IN_DIM;
        let o2 = o1 + HID_DIM;
        let o3 = o2 + HID_DIM * HID_DIM;
        let o4 = o3 + HID_DIM;
        let o5 = o4 + STATE_DIM * HID_DIM;
        (
            &self.data[0..o1],
            &self.data[o1..o2],
            &self.data[o2..o3],
            &self.data[o3..o4],
            &self.data[o4..o5],
            &self.data[o5..PARAM_COUNT],
        )
    }

    #[inline]
    pub fn slices_mut(
        &mut self,
    ) -> (
        &mut [f32],
        &mut [f32],
        &mut [f32],
        &mut [f32],
        &mut [f32],
        &mut [f32],
    ) {
        let o1 = HID_DIM * IN_DIM;
        let o2 = o1 + HID_DIM;
        let o3 = o2 + HID_DIM * HID_DIM;
        let o4 = o3 + HID_DIM;
        let o5 = o4 + STATE_DIM * HID_DIM;
        let (w1, rest) = self.data.split_at_mut(o1);
        let (b1, rest) = rest.split_at_mut(o2 - o1);
        let (w2, rest) = rest.split_at_mut(o3 - o2);
        let (b2, rest) = rest.split_at_mut(o4 - o3);
        let (w3, b3) = rest.split_at_mut(o5 - o4);
        (w1, b1, w2, b2, w3, b3)
    }
}

#[inline]
pub fn dot_relaxed(a: &[f32], b: &[f32]) -> f32 {
    let mut acc = f32x4_splat(0.0);
    let mut i = 0usize;
    while i + 4 <= a.len() {
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f32x4_relaxed_madd(va, vb, acc);
        }
        i += 4;
    }
    let mut s = f32x4_extract_lane::<0>(acc)
        + f32x4_extract_lane::<1>(acc)
        + f32x4_extract_lane::<2>(acc)
        + f32x4_extract_lane::<3>(acc);
    while i < a.len() {
        s += a[i] * b[i];
        i += 1;
    }
    s
}

#[inline]
fn build_input(z: &SVector<f32, STATE_DIM>, t: f32) -> [f32; IN_DIM] {
    [
        z[0],
        z[1],
        z[2],
        z[3],
        t,
        libm::sinf(core::f32::consts::PI * t),
        libm::cosf(core::f32::consts::PI * t),
        t * t,
    ]
}

pub fn eval_vector_field(
    params: &VectorFieldParams,
    z: &SVector<f32, STATE_DIM>,
    t: f32,
) -> SVector<f32, STATE_DIM> {
    let (w1, b1, w2, b2, w3, b3) = params.slices();
    let x = build_input(z, t);

    let mut h1 = [0.0f32; HID_DIM];
    for r in 0..HID_DIM {
        let pre = dot_relaxed(&w1[r * IN_DIM..(r + 1) * IN_DIM], &x) + b1[r];
        h1[r] = libm::tanhf(pre);
    }

    let mut h2 = [0.0f32; HID_DIM];
    for r in 0..HID_DIM {
        let pre = dot_relaxed(&w2[r * HID_DIM..(r + 1) * HID_DIM], &h1) + b2[r];
        h2[r] = libm::tanhf(pre) + h1[r];
    }

    let mut out = SVector::<f32, STATE_DIM>::zeros();
    for r in 0..STATE_DIM {
        out[r] = dot_relaxed(&w3[r * HID_DIM..(r + 1) * HID_DIM], &h2) + b3[r];
    }
    out
}

/// Evaluates f(z, t) and the exact Vector-Jacobian Product:
///   (f(z, t), (df/dz)^T * adj, (df/dtheta)^T * adj)
pub fn eval_with_vjp(
    params: &VectorFieldParams,
    z: &SVector<f32, STATE_DIM>,
    t: f32,
    adj: &SVector<f32, STATE_DIM>,
    grad_accum: &mut VectorFieldParams,
    grad_scale: f32,
) -> (SVector<f32, STATE_DIM>, SVector<f32, STATE_DIM>) {
    let (w1, b1, w2, b2, w3, b3) = params.slices();
    let x = build_input(z, t);

    let mut h1 = [0.0f32; HID_DIM];
    for r in 0..HID_DIM {
        let pre = dot_relaxed(&w1[r * IN_DIM..(r + 1) * IN_DIM], &x) + b1[r];
        h1[r] = libm::tanhf(pre);
    }

    let mut h2_tanh = [0.0f32; HID_DIM];
    let mut h2 = [0.0f32; HID_DIM];
    for r in 0..HID_DIM {
        let pre = dot_relaxed(&w2[r * HID_DIM..(r + 1) * HID_DIM], &h1) + b2[r];
        let th = libm::tanhf(pre);
        h2_tanh[r] = th;
        h2[r] = th + h1[r];
    }

    let mut f_out = SVector::<f32, STATE_DIM>::zeros();
    for r in 0..STATE_DIM {
        f_out[r] = dot_relaxed(&w3[r * HID_DIM..(r + 1) * HID_DIM], &h2) + b3[r];
    }

    let (gw1, gb1, gw2, gb2, gw3, gb3) = grad_accum.slices_mut();

    // Backprop through output layer
    let mut dh2 = [0.0f32; HID_DIM];
    for r in 0..STATE_DIM {
        let a = adj[r];
        gb3[r] += grad_scale * a;
        let sa = grad_scale * a;
        let w3_row = &w3[r * HID_DIM..(r + 1) * HID_DIM];
        let gw3_row = &mut gw3[r * HID_DIM..(r + 1) * HID_DIM];
        for c in 0..HID_DIM {
            gw3_row[c] += sa * h2[c];
            dh2[c] += a * w3_row[c];
        }
    }

    // Backprop through residual layer 2: h2 = tanh(pre2) + h1
    let mut dh1 = [0.0f32; HID_DIM];
    for r in 0..HID_DIM {
        dh1[r] = dh2[r];
        let dpre2 = dh2[r] * (1.0 - h2_tanh[r] * h2_tanh[r]);
        gb2[r] += grad_scale * dpre2;
        let sd = grad_scale * dpre2;
        let w2_row = &w2[r * HID_DIM..(r + 1) * HID_DIM];
        let gw2_row = &mut gw2[r * HID_DIM..(r + 1) * HID_DIM];

        let vsd = f32x4_splat(sd);
        let vd = f32x4_splat(dpre2);
        let mut c = 0usize;
        while c + 4 <= HID_DIM {
            unsafe {
                let vh1 = v128_load(h1.as_ptr().add(c) as *const v128);
                let vgw = v128_load(gw2_row.as_ptr().add(c) as *const v128);
                v128_store(gw2_row.as_mut_ptr().add(c) as *mut v128, f32x4_relaxed_madd(vh1, vsd, vgw));

                let vw2 = v128_load(w2_row.as_ptr().add(c) as *const v128);
                let vdh1 = v128_load(dh1.as_ptr().add(c) as *const v128);
                v128_store(dh1.as_mut_ptr().add(c) as *mut v128, f32x4_relaxed_madd(vw2, vd, vdh1));
            }
            c += 4;
        }
    }

    // Backprop through layer 1: h1 = tanh(pre1)
    let mut dx = [0.0f32; IN_DIM];
    for r in 0..HID_DIM {
        let dpre1 = dh1[r] * (1.0 - h1[r] * h1[r]);
        gb1[r] += grad_scale * dpre1;
        let sd = grad_scale * dpre1;
        let w1_row = &w1[r * IN_DIM..(r + 1) * IN_DIM];
        let gw1_row = &mut gw1[r * IN_DIM..(r + 1) * IN_DIM];
        for c in 0..IN_DIM {
            gw1_row[c] += sd * x[c];
            dx[c] += dpre1 * w1_row[c];
        }
    }

    let dz = SVector::<f32, STATE_DIM>::new(dx[0], dx[1], dx[2], dx[3]);
    (f_out, dz)
}
