use core::arch::wasm32::*;
use nalgebra::DMatrix;
use smallvec::SmallVec;

use crate::dataset::{FEAT_DIM, NUM_CLASSES};

pub struct ScatterMatrices {
    pub sw: DMatrix<f64>,
    pub sb: DMatrix<f64>,
    pub class_means: Vec<f32>,
    pub global_mean: Vec<f32>,
    pub class_counts: SmallVec<[usize; 8]>,
}

#[inline]
pub fn dot_f32_relaxed(a: &[f32], b: &[f32]) -> f32 {
    debug_assert_eq!(a.len(), b.len());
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
    let mut sum = f32x4_extract_lane::<0>(acc)
        + f32x4_extract_lane::<1>(acc)
        + f32x4_extract_lane::<2>(acc)
        + f32x4_extract_lane::<3>(acc);
    while i < a.len() {
        sum += a[i] * b[i];
        i += 1;
    }
    sum
}

#[inline]
fn axpy_f32_relaxed(dst: &mut [f32], src: &[f32], alpha: f32) {
    let va = f32x4_splat(alpha);
    let mut i = 0usize;
    while i + 4 <= dst.len() {
        unsafe {
            let vd = v128_load(dst.as_ptr().add(i) as *const v128);
            let vs = v128_load(src.as_ptr().add(i) as *const v128);
            let res = f32x4_relaxed_madd(vs, va, vd);
            v128_store(dst.as_mut_ptr().add(i) as *mut v128, res);
        }
        i += 4;
    }
    while i < dst.len() {
        dst[i] += alpha * src[i];
        i += 1;
    }
}

pub fn compute_scatter_matrices(x: &[f32], y: &[usize], dim: usize, num_classes: usize) -> ScatterMatrices {
    let n = y.len();
    let mut class_means = vec![0.0f32; num_classes * dim];
    let mut global_mean = vec![0.0f32; dim];
    let mut class_counts: SmallVec<[usize; 8]> = smallvec::smallvec![0; num_classes];

    for (idx, &c) in y.iter().enumerate() {
        class_counts[c] += 1;
        let row = &x[idx * dim..(idx + 1) * dim];
        axpy_f32_relaxed(&mut class_means[c * dim..(c + 1) * dim], row, 1.0);
        axpy_f32_relaxed(&mut global_mean, row, 1.0);
    }

    let inv_n = 1.0 / (n as f32);
    for v in &mut global_mean {
        *v *= inv_n;
    }
    for c in 0..num_classes {
        let inv_c = 1.0 / (class_counts[c].max(1) as f32);
        for d in 0..dim {
            class_means[c * dim + d] *= inv_c;
        }
    }

    // Centered sample matrix per class for fast symmetric S_W accumulation
    let mut sw = DMatrix::<f64>::zeros(dim, dim);
    let mut diff = [0.0f32; FEAT_DIM];

    for (idx, &c) in y.iter().enumerate() {
        let row = &x[idx * dim..(idx + 1) * dim];
        let mu_c = &class_means[c * dim..(c + 1) * dim];
        for d in 0..dim {
            diff[d] = row[d] - mu_c[d];
        }
        // Accumulate upper triangle using f64x2_relaxed_madd-friendly loop, then mirror
        for i in 0..dim {
            let di = diff[i] as f64;
            let v_di = f64x2_splat(di);
            let mut j = i;
            while j + 2 <= dim {
                let dj0 = diff[j] as f64;
                let dj1 = diff[j + 1] as f64;
                let v_dj = f64x2(dj0, dj1);
                let cur = f64x2(sw[(i, j)], sw[(i, j + 1)]);
                let upd = f64x2_relaxed_madd(v_di, v_dj, cur);
                sw[(i, j)] = f64x2_extract_lane::<0>(upd);
                sw[(i, j + 1)] = f64x2_extract_lane::<1>(upd);
                j += 2;
            }
            while j < dim {
                sw[(i, j)] += di * (diff[j] as f64);
                j += 1;
            }
        }
    }

    for i in 0..dim {
        for j in 0..i {
            sw[(i, j)] = sw[(j, i)];
        }
    }

    let mut sb = DMatrix::<f64>::zeros(dim, dim);
    for c in 0..num_classes {
        let nc = class_counts[c] as f64;
        if nc == 0.0 {
            continue;
        }
        let mu_c = &class_means[c * dim..(c + 1) * dim];
        for i in 0..dim {
            let di = (mu_c[i] - global_mean[i]) as f64;
            for j in i..dim {
                let dj = (mu_c[j] - global_mean[j]) as f64;
                sb[(i, j)] += nc * di * dj;
            }
        }
    }
    for i in 0..dim {
        for j in 0..i {
            sb[(i, j)] = sb[(j, i)];
        }
    }

    debug_assert_eq!(num_classes, NUM_CLASSES);
    ScatterMatrices {
        sw,
        sb,
        class_means,
        global_mean,
        class_counts,
    }
}
