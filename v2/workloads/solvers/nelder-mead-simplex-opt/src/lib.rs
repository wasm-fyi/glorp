use core::arch::wasm32::*;
use xxhash_rust::xxh3::xxh3_64;

pub const MAX_DIM: usize = 16;

#[derive(Clone, Copy)]
pub struct SimplexStats {
    pub f_best: f64,
    pub evals: u32,
    pub reflections: u32,
    pub expansions: u32,
    pub contractions: u32,
    pub shrinks: u32,
}

/// SIMD-accelerated vector linear combination: dst[i] = a[i] + scale * (b[i] - c[i])
#[inline]
fn simd_deform(dst: &mut [f64; MAX_DIM], a: &[f64; MAX_DIM], b: &[f64; MAX_DIM], c: &[f64; MAX_DIM], scale: f64, dim: usize) {
    let vs = f64x2_splat(scale);
    let mut i = 0;
    while i + 2 <= dim {
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            let vc = v128_load(c.as_ptr().add(i) as *const v128);
            let res = f64x2_add(va, f64x2_mul(vs, f64x2_sub(vb, vc)));
            v128_store(dst.as_mut_ptr().add(i) as *mut v128, res);
        }
        i += 2;
    }
    while i < dim {
        dst[i] = a[i] + scale * (b[i] - c[i]);
        i += 1;
    }
}

/// SIMD-accelerated centroid of the best `dim` vertices (excluding worst vertex at index `dim`)
#[inline]
fn simd_centroid(vertices: &[[f64; MAX_DIM]; MAX_DIM + 1], centroid: &mut [f64; MAX_DIM], dim: usize) {
    let inv_n = f64x2_splat(1.0 / (dim as f64));
    let mut i = 0;
    while i + 2 <= dim {
        let mut sum = f64x2_splat(0.0);
        for v in 0..dim {
            unsafe {
                let vv = v128_load(vertices[v].as_ptr().add(i) as *const v128);
                sum = f64x2_add(sum, vv);
            }
        }
        unsafe {
            v128_store(centroid.as_mut_ptr().add(i) as *mut v128, f64x2_mul(sum, inv_n));
        }
        i += 2;
    }
    while i < dim {
        let mut s = 0.0;
        for v in 0..dim {
            s += vertices[v][i];
        }
        centroid[i] = s / (dim as f64);
        i += 1;
    }
}

/// SIMD squared distance between two vectors
#[inline]
fn simd_sq_dist(a: &[f64; MAX_DIM], b: &[f64; MAX_DIM], dim: usize) -> f64 {
    let mut acc = f64x2_splat(0.0);
    let mut i = 0;
    while i + 2 <= dim {
        unsafe {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            let d = f64x2_sub(va, vb);
            acc = f64x2_add(acc, f64x2_mul(d, d));
        }
        i += 2;
    }
    let mut s = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
    while i < dim {
        let d = a[i] - b[i];
        s += d * d;
        i += 1;
    }
    s
}

/// Gao-Han (2012) dimension-adaptive Nelder-Mead simplex optimizer.
pub fn minimize_nelder_mead<F>(
    dim: usize,
    x0: &[f64; MAX_DIM],
    init_step: f64,
    max_evals: u32,
    tol: f64,
    mut obj: F,
) -> ([f64; MAX_DIM], SimplexStats)
where
    F: FnMut(&[f64; MAX_DIM], usize) -> f64,
{
    let n = dim as f64;
    // Gao-Han adaptive parameters
    let alpha = 1.0_f64;
    let beta = 1.0_f64 + 2.0_f64 / n;
    let gamma = 0.75_f64 - 1.0_f64 / (2.0_f64 * n);
    let delta = 1.0_f64 - 1.0_f64 / n;

    let mut vertices = [[0.0_f64; MAX_DIM]; MAX_DIM + 1];
    let mut fvals = [0.0_f64; MAX_DIM + 1];
    let mut centroid = [0.0_f64; MAX_DIM];
    let mut xr = [0.0_f64; MAX_DIM];
    let mut xe = [0.0_f64; MAX_DIM];
    let mut xc = [0.0_f64; MAX_DIM];

    // Initialize n+1 simplex vertices
    vertices[0] = *x0;
    fvals[0] = obj(&vertices[0], dim);
    let mut evals: u32 = 1;

    for i in 0..dim {
        vertices[i + 1] = *x0;
        let step = if libm::fabs(x0[i]) > 1e-6 {
            init_step * libm::fabs(x0[i])
        } else {
            init_step
        };
        vertices[i + 1][i] += step;
        fvals[i + 1] = obj(&vertices[i + 1], dim);
        evals += 1;
    }

    let mut stats = SimplexStats {
        f_best: fvals[0],
        evals,
        reflections: 0,
        expansions: 0,
        contractions: 0,
        shrinks: 0,
    };

    let sort_simplex = |verts: &mut [[f64; MAX_DIM]; MAX_DIM + 1], vals: &mut [f64; MAX_DIM + 1]| {
        for a in 1..=dim {
            let kv = vals[a];
            let kpt = verts[a];
            let mut b = a;
            while b > 0 && vals[b - 1] > kv {
                vals[b] = vals[b - 1];
                verts[b] = verts[b - 1];
                b -= 1;
            }
            vals[b] = kv;
            verts[b] = kpt;
        }
    };

    sort_simplex(&mut vertices, &mut fvals);

    while stats.evals < max_evals {
        // Convergence check: function spread and simplex diameter
        let f_diff = libm::fabs(fvals[dim] - fvals[0]);
        let mut max_d2 = 0.0_f64;
        for v in 1..=dim {
            let d2 = simd_sq_dist(&vertices[0], &vertices[v], dim);
            if d2 > max_d2 {
                max_d2 = d2;
            }
        }
        if f_diff < tol && max_d2 < tol * tol {
            break;
        }

        simd_centroid(&vertices, &mut centroid, dim);

        // Reflect: xr = centroid + alpha * (centroid - x_worst)
        simd_deform(&mut xr, &centroid, &centroid, &vertices[dim], alpha, dim);
        let fr = obj(&xr, dim);
        stats.evals += 1;
        stats.reflections += 1;

        if fr >= fvals[0] && fr < fvals[dim - 1] {
            vertices[dim] = xr;
            fvals[dim] = fr;
        } else if fr < fvals[0] {
            // Expand: xe = centroid + beta * (xr - centroid)
            simd_deform(&mut xe, &centroid, &xr, &centroid, beta, dim);
            let fe = obj(&xe, dim);
            stats.evals += 1;
            stats.expansions += 1;
            if fe < fr {
                vertices[dim] = xe;
                fvals[dim] = fe;
            } else {
                vertices[dim] = xr;
                fvals[dim] = fr;
            }
        } else {
            // Contraction
            let mut contracted_ok = false;
            if fr < fvals[dim] {
                // Outside contraction: xc = centroid + gamma * (xr - centroid)
                simd_deform(&mut xc, &centroid, &xr, &centroid, gamma, dim);
                let fc = obj(&xc, dim);
                stats.evals += 1;
                stats.contractions += 1;
                if fc <= fr {
                    vertices[dim] = xc;
                    fvals[dim] = fc;
                    contracted_ok = true;
                }
            } else {
                // Inside contraction: xc = centroid - gamma * (centroid - x_worst)
                simd_deform(&mut xc, &centroid, &vertices[dim], &centroid, gamma, dim);
                let fc = obj(&xc, dim);
                stats.evals += 1;
                stats.contractions += 1;
                if fc < fvals[dim] {
                    vertices[dim] = xc;
                    fvals[dim] = fc;
                    contracted_ok = true;
                }
            }

            if !contracted_ok {
                // Shrink all vertices except best toward vertices[0]
                stats.shrinks += 1;
                for v in 1..=dim {
                    let best = vertices[0];
                    let cur = vertices[v];
                    simd_deform(&mut vertices[v], &best, &cur, &best, delta, dim);
                    fvals[v] = obj(&vertices[v], dim);
                    stats.evals += 1;
                }
            }
        }

        sort_simplex(&mut vertices, &mut fvals);
    }

    stats.f_best = fvals[0];
    (vertices[0], stats)
}

/// Deterministic engineering & non-differentiable test objectives
fn eval_sphere_kink(x: &[f64; MAX_DIM], dim: usize) -> f64 {
    let mut s = 0.0;
    for i in 0..dim {
        let target = 0.25 * ((i as f64) + 1.0);
        let d = x[i] - target;
        s += d * d + 0.05 * libm::fabs(d);
    }
    s
}

fn eval_rosenbrock(x: &[f64; MAX_DIM], dim: usize) -> f64 {
    let mut s = 0.0;
    for i in 0..(dim - 1) {
        let t1 = x[i + 1] - x[i] * x[i];
        let t2 = 1.0 - x[i];
        s += 100.0 * t1 * t1 + t2 * t2;
    }
    s
}

fn eval_noisy_spring_design(x: &[f64; MAX_DIM], dim: usize) -> f64 {
    let mut s = 0.0;
    for i in 0..dim {
        let target = libm::sin(0.7 * (i as f64 + 1.0));
        let d = x[i] - target;
        // Piecewise non-smooth ripple + L1 regularization
        let ripple = 0.02 * libm::fabs(libm::sin(13.0 * d));
        s += (1.0 + 0.2 * (i as f64)) * d * d + 0.04 * libm::fabs(d) + ripple;
        if i + 1 < dim {
            let coup = x[i] + 0.5 * x[i + 1] - 0.8;
            if coup > 0.0 {
                s += 25.0 * coup * coup + 0.5 * coup;
            }
        }
    }
    s
}

fn eval_welded_vessel_penalty(x: &[f64; MAX_DIM], dim: usize) -> f64 {
    let mut cost = 0.0;
    let mut sum_x = 0.0;
    for i in 0..dim {
        let v = x[i];
        cost += (1.0 + 0.1 * (i as f64)) * (v - 0.5) * (v - 0.5) + 0.03 * libm::fabs(v);
        sum_x += v;
        if v < -1.5 {
            let viol = -1.5 - v;
            cost += 500.0 * viol * viol + 10.0 * viol;
        }
    }
    let g1 = 2.0 - sum_x;
    if g1 > 0.0 {
        cost += 200.0 * g1 * g1 + 5.0 * g1;
    }
    cost
}

#[inline]
fn round_u64(v: f64) -> u64 {
    (libm::round(v) as i64) as u64
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest_words = [0u64; 32];
    let mut w_idx = 0usize;

    // 1. Analytical self-check: 4D Sphere + L1 kink (known minimum = 0.0 at x_i = 0.25*(i+1))
    {
        let mut x0 = [0.0_f64; MAX_DIM];
        for i in 0..4 {
            x0[i] = -1.5 + 0.4 * (i as f64);
        }
        let (sol, st) = minimize_nelder_mead(4, &x0, 0.25, 2500, 1e-10, eval_sphere_kink);
        if st.f_best > 1e-4 {
            return 0xDEAD_0001;
        }
        digest_words[w_idx] = round_u64(st.f_best * 1e9) ^ (st.evals as u64);
        w_idx += 1;
        for i in 0..4 {
            digest_words[w_idx] = round_u64(sol[i] * 1e6);
            w_idx += 1;
        }
    }

    // 2. 8D Rosenbrock with restart
    {
        let mut x = [0.0_f64; MAX_DIM];
        for i in 0..8 {
            x[i] = if i % 2 == 0 { -1.2 } else { 1.0 };
        }
        let mut total_evals = 0u32;
        let mut best_f = 1e30;
        for r in 0..3 {
            let step = if r == 0 { 0.3 } else { 0.08 / ((r as f64) + 1.0) };
            let (sol, st) = minimize_nelder_mead(8, &x, step, 3500, 1e-9, eval_rosenbrock);
            x = sol;
            best_f = st.f_best;
            total_evals += st.evals + st.expansions + st.contractions;
        }
        digest_words[w_idx] = round_u64(best_f * 1e6) ^ (total_evals as u64);
        w_idx += 1;
    }

    // 3. 12D Noisy non-differentiable spring design
    {
        let mut x0 = [0.0_f64; MAX_DIM];
        for i in 0..12 {
            x0[i] = 0.75 - 0.1 * (i as f64);
        }
        let (sol, st) = minimize_nelder_mead(12, &x0, 0.35, 4500, 1e-8, eval_noisy_spring_design);
        digest_words[w_idx] = round_u64(st.f_best * 1e6) ^ ((st.shrinks as u64) << 16);
        w_idx += 1;
        digest_words[w_idx] = round_u64((sol[0] + sol[5] + sol[11]) * 1e6);
        w_idx += 1;
    }

    // 4. 16D Constrained engineering penalty objective
    {
        let mut x0 = [0.0_f64; MAX_DIM];
        for i in 0..16 {
            x0[i] = -0.5 + 0.08 * (i as f64);
        }
        let (sol, st) = minimize_nelder_mead(16, &x0, 0.30, 5000, 1e-8, eval_welded_vessel_penalty);
        digest_words[w_idx] = round_u64(st.f_best * 1e6) ^ (st.reflections as u64);
        w_idx += 1;
        for i in 0..4 {
            digest_words[w_idx] = round_u64(sol[i * 4] * 1e6);
            w_idx += 1;
        }
    }

    let bytes = unsafe {
        core::slice::from_raw_parts(digest_words.as_ptr() as *const u8, w_idx * 8)
    };
    xxh3_64(bytes)
}
