use alloc::vec;
use alloc::vec::Vec;

pub const INF_DIST: f64 = 1.0e20;
pub const NO_SITE: u32 = u32::MAX;

pub struct EdtScratch {
    v: Vec<usize>,
    z: Vec<f64>,
    line_in: Vec<f64>,
    line_out: Vec<f64>,
    site_in: Vec<u32>,
    site_out: Vec<u32>,
}

impl EdtScratch {
    pub fn new(max_dim: usize) -> Self {
        Self {
            v: vec![0usize; max_dim],
            z: vec![0.0f64; max_dim + 1],
            line_in: vec![0.0f64; max_dim],
            line_out: vec![0.0f64; max_dim],
            site_in: vec![NO_SITE; max_dim],
            site_out: vec![NO_SITE; max_dim],
        }
    }
}

pub struct EdtSummary {
    pub total_parabolas_kept: u64,
    pub max_sq_dist: u64,
    pub sum_sq_dist: u64,
    pub verified_cells: u64,
    pub violation_count: u64,
}

/// Felzenszwalb-Huttenlocher 1D squared Euclidean distance transform on a sampled function `f`.
/// Maintains the lower envelope of parabolas `(q - r)^2 + f[r]` using stack `v` and breakpoints `z`.
/// Also propagates nearest-site indices so 2D Voronoi assignment can be verified exactly.
pub fn edt_1d_parabola(
    n: usize,
    f: &[f64],
    d: &mut [f64],
    v: &mut [usize],
    z: &mut [f64],
    site_in: &[u32],
    site_out: &mut [u32],
) -> u64 {
    if n == 0 {
        return 0;
    }

    let mut k: usize = 0;
    v[0] = 0;
    z[0] = f64::NEG_INFINITY;
    z[1] = f64::INFINITY;

    for q in 1..n {
        let fq = f[q];
        if fq >= INF_DIST * 0.5 {
            // An infinite parabola never lowers the envelope over finite ones,
            // and if all prior parabolas are also infinite, keep index 0 as sentinel.
            continue;
        }
        // If current apex at k is infinite, replace it immediately.
        if f[v[k]] >= INF_DIST * 0.5 && k == 0 {
            v[0] = q;
            z[0] = f64::NEG_INFINITY;
            z[1] = f64::INFINITY;
            continue;
        }

        let qf = q as f64;
        let q2 = qf * qf;
        let mut s: f64;
        loop {
            let vk = v[k];
            let vkf = vk as f64;
            let denom = 2.0 * (qf - vkf);
            s = ((fq + q2) - (f[vk] + vkf * vkf)) / denom;
            if s <= z[k] {
                if k == 0 {
                    // Replace root parabola
                    break;
                }
                k -= 1;
            } else {
                k += 1;
                break;
            }
        }
        v[k] = q;
        z[k] = s;
        z[k + 1] = f64::INFINITY;
    }

    let kept = (k + 1) as u64;
    let mut env_idx = 0usize;
    for q in 0..n {
        let qf = q as f64;
        while z[env_idx + 1] < qf {
            env_idx += 1;
        }
        let r = v[env_idx];
        let diff = qf - (r as f64);
        let val = diff * diff + f[r];
        d[q] = if val > INF_DIST { INF_DIST } else { val };
        site_out[q] = site_in[r];
    }

    kept
}

/// Computes exact 2D squared Euclidean distance transform in-place on `grid` (`width * height`)
/// and propagates exact nearest feature site index in `sites`.
pub fn edt_2d_exact(
    width: usize,
    height: usize,
    grid: &mut [f64],
    sites: &mut [u32],
    scratch: &mut EdtScratch,
    verify_voronoi: bool,
) -> EdtSummary {
    let mut total_parabolas_kept = 0u64;

    // Pass 1: 1D EDT along each column
    for x in 0..width {
        for y in 0..height {
            let idx = y * width + x;
            scratch.line_in[y] = grid[idx];
            scratch.site_in[y] = sites[idx];
        }
        total_parabolas_kept += edt_1d_parabola(
            height,
            &scratch.line_in[..height],
            &mut scratch.line_out[..height],
            &mut scratch.v[..height],
            &mut scratch.z[..=height],
            &scratch.site_in[..height],
            &mut scratch.site_out[..height],
        );
        for y in 0..height {
            let idx = y * width + x;
            grid[idx] = scratch.line_out[y];
            sites[idx] = scratch.site_out[y];
        }
    }

    // Pass 2: 1D EDT along each row
    for y in 0..height {
        let row_off = y * width;
        scratch.line_in[..width].copy_from_slice(&grid[row_off..row_off + width]);
        scratch.site_in[..width].copy_from_slice(&sites[row_off..row_off + width]);
        total_parabolas_kept += edt_1d_parabola(
            width,
            &scratch.line_in[..width],
            &mut scratch.line_out[..width],
            &mut scratch.v[..width],
            &mut scratch.z[..=width],
            &scratch.site_in[..width],
            &mut scratch.site_out[..width],
        );
        grid[row_off..row_off + width].copy_from_slice(&scratch.line_out[..width]);
        sites[row_off..row_off + width].copy_from_slice(&scratch.site_out[..width]);
    }

    let mut max_sq_dist = 0u64;
    let mut sum_sq_dist = 0u64;
    let mut verified_cells = 0u64;
    let mut violation_count = 0u64;

    for y in 0..height {
        for x in 0..width {
            let idx = y * width + x;
            let val = grid[idx];
            let q = (val + 0.5) as u64;
            if val < INF_DIST * 0.5 {
                if q > max_sq_dist {
                    max_sq_dist = q;
                }
                sum_sq_dist = sum_sq_dist.wrapping_add(q);
            }
            if verify_voronoi {
                let s = sites[idx];
                if s != NO_SITE {
                    let sx = (s as usize) % width;
                    let sy = (s as usize) / width;
                    let dx = (x as isize) - (sx as isize);
                    let dy = (y as isize) - (sy as isize);
                    let expected_sq = (dx * dx + dy * dy) as u64;
                    verified_cells += 1;
                    if expected_sq != q {
                        violation_count += 1;
                    }
                }
            }
        }
    }

    EdtSummary {
        total_parabolas_kept,
        max_sq_dist,
        sum_sq_dist,
        verified_cells,
        violation_count,
    }
}
