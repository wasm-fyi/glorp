use core::arch::wasm32::{
    f32x4, f32x4_extract_lane, f32x4_mul, f32x4_relaxed_madd, f32x4_relaxed_nmadd, f32x4_splat,
};

use crate::ghost_fluid::GhostFluidSystem;
use crate::levelset::{idx, CELLS, NX, NY};

#[inline]
fn relaxed_dot(a: &[f32], b: &[f32]) -> f32 {
    let mut acc = f32x4_splat(0.0);
    let mut i = 0;
    while i + 4 <= a.len() {
        let va = f32x4(a[i], a[i + 1], a[i + 2], a[i + 3]);
        let vb = f32x4(b[i], b[i + 1], b[i + 2], b[i + 3]);
        acc = f32x4_relaxed_madd(va, vb, acc);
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
fn relaxed_axpy(y: &mut [f32], alpha: f32, x: &[f32]) {
    let va = f32x4_splat(alpha);
    let mut i = 0;
    while i + 4 <= y.len() {
        let vx = f32x4(x[i], x[i + 1], x[i + 2], x[i + 3]);
        let vy = f32x4(y[i], y[i + 1], y[i + 2], y[i + 3]);
        let out = f32x4_relaxed_madd(va, vx, vy);
        y[i] = f32x4_extract_lane::<0>(out);
        y[i + 1] = f32x4_extract_lane::<1>(out);
        y[i + 2] = f32x4_extract_lane::<2>(out);
        y[i + 3] = f32x4_extract_lane::<3>(out);
        i += 4;
    }
    while i < y.len() {
        y[i] += alpha * x[i];
        i += 1;
    }
}

#[inline]
fn relaxed_xpay(p: &mut [f32], beta: f32, z: &[f32]) {
    let vb = f32x4_splat(beta);
    let mut i = 0;
    while i + 4 <= p.len() {
        let vp = f32x4(p[i], p[i + 1], p[i + 2], p[i + 3]);
        let vz = f32x4(z[i], z[i + 1], z[i + 2], z[i + 3]);
        let out = f32x4_relaxed_madd(vb, vp, vz);
        p[i] = f32x4_extract_lane::<0>(out);
        p[i + 1] = f32x4_extract_lane::<1>(out);
        p[i + 2] = f32x4_extract_lane::<2>(out);
        p[i + 3] = f32x4_extract_lane::<3>(out);
        i += 4;
    }
    while i < p.len() {
        p[i] = z[i] + beta * p[i];
        i += 1;
    }
}

fn apply_sym_poisson(sys: &GhostFluidSystem, x_vec: &[f32], out: &mut [f32]) {
    for i in 0..CELLS {
        out[i] = sys.ap[i] * x_vec[i];
    }
    for y in 1..(NY - 1) {
        for x in 1..(NX - 1) {
            let id = idx(x, y);
            let nbr = sys.aw[id] * x_vec[idx(x - 1, y)]
                + sys.ae[id] * x_vec[idx(x + 1, y)]
                + sys.as_[id] * x_vec[idx(x, y - 1)]
                + sys.an[id] * x_vec[idx(x, y + 1)];
            out[id] -= nbr;
        }
    }
}

pub fn solve_gfm_pcg(sys: &mut GhostFluidSystem, max_iters: usize) -> f32 {
    let mut r = vec![0.0f32; CELLS];
    let mut z = vec![0.0f32; CELLS];
    let mut dir = vec![0.0f32; CELLS];
    let mut ap_dir = vec![0.0f32; CELLS];

    // r = rhs - A * p
    apply_sym_poisson(sys, &sys.p, &mut ap_dir);
    for i in 0..CELLS {
        r[i] = sys.rhs[i] - ap_dir[i];
        z[i] = r[i] / sys.ap[i];
        dir[i] = z[i];
    }

    let mut rz = relaxed_dot(&r, &z);
    for _ in 0..max_iters {
        if rz <= 1.0e-8 {
            break;
        }
        apply_sym_poisson(sys, &dir, &mut ap_dir);
        let denom = relaxed_dot(&dir, &ap_dir);
        if denom <= 1.0e-10 {
            break;
        }
        let alpha = rz / denom;
        relaxed_axpy(&mut sys.p, alpha, &dir);

        // r = r - alpha * ap_dir using relaxed_nmadd
        let va = f32x4_splat(alpha);
        let mut i = 0;
        while i + 4 <= CELLS {
            let vr = f32x4(r[i], r[i + 1], r[i + 2], r[i + 3]);
            let vq = f32x4(ap_dir[i], ap_dir[i + 1], ap_dir[i + 2], ap_dir[i + 3]);
            let nr = f32x4_relaxed_nmadd(va, vq, vr);
            let invd = f32x4(1.0 / sys.ap[i], 1.0 / sys.ap[i + 1], 1.0 / sys.ap[i + 2], 1.0 / sys.ap[i + 3]);
            let vz = f32x4_mul(nr, invd);
            r[i] = f32x4_extract_lane::<0>(nr);
            r[i + 1] = f32x4_extract_lane::<1>(nr);
            r[i + 2] = f32x4_extract_lane::<2>(nr);
            r[i + 3] = f32x4_extract_lane::<3>(nr);
            z[i] = f32x4_extract_lane::<0>(vz);
            z[i + 1] = f32x4_extract_lane::<1>(vz);
            z[i + 2] = f32x4_extract_lane::<2>(vz);
            z[i + 3] = f32x4_extract_lane::<3>(vz);
            i += 4;
        }
        while i < CELLS {
            r[i] -= alpha * ap_dir[i];
            z[i] = r[i] / sys.ap[i];
            i += 1;
        }

        let rz_new = relaxed_dot(&r, &z);
        let beta = rz_new / rz;
        relaxed_xpay(&mut dir, beta, &z);
        rz = rz_new;
    }
    rz
}
