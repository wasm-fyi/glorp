use alloc::vec;
use alloc::vec::Vec;
use rand_chacha::ChaCha8Rng;
use rand_core::{RngCore, SeedableRng};

use crate::edt::{INF_DIST, NO_SITE};

pub struct Scene {
    pub width: usize,
    pub height: usize,
    pub verify_voronoi: bool,
    pub grid: Vec<f64>,
    pub sites: Vec<u32>,
}

fn mark_feature(width: usize, height: usize, x: usize, y: usize, grid: &mut [f64], sites: &mut [u32]) {
    if x < width && y < height {
        let idx = y * width + x;
        grid[idx] = 0.0;
        sites[idx] = idx as u32;
    }
}

/// Scene 1: 128x128 seeded Voronoi obstacle scatter with border seeds.
fn build_voronoi_scatter() -> Scene {
    let w = 128usize;
    let h = 128usize;
    let mut grid = vec![INF_DIST; w * h];
    let mut sites = vec![NO_SITE; w * h];
    let mut rng = ChaCha8Rng::seed_from_u64(0x4645_4C5A_454E_0001);

    for _ in 0..180 {
        let x = (rng.next_u32() as usize) % w;
        let y = (rng.next_u32() as usize) % h;
        mark_feature(w, h, x, y, &mut grid, &mut sites);
    }
    // Add a few short diagonal segments
    for t in 0..24 {
        mark_feature(w, h, 18 + t, 22 + t / 2, &mut grid, &mut sites);
        mark_feature(w, h, 96 - t, 88 + t / 3, &mut grid, &mut sites);
    }

    Scene {
        width: w,
        height: h,
        verify_voronoi: true,
        grid,
        sites,
    }
}

/// Scene 2: 160x120 comb / spiral maze walls with periodic doorways.
fn build_maze_corridors() -> Scene {
    let w = 160usize;
    let h = 120usize;
    let mut grid = vec![INF_DIST; w * h];
    let mut sites = vec![NO_SITE; w * h];

    // Outer perimeter walls
    for x in 0..w {
        mark_feature(w, h, x, 0, &mut grid, &mut sites);
        mark_feature(w, h, x, h - 1, &mut grid, &mut sites);
    }
    for y in 0..h {
        mark_feature(w, h, 0, y, &mut grid, &mut sites);
        mark_feature(w, h, w - 1, y, &mut grid, &mut sites);
    }

    // Interleaved comb baffles
    for col in (12..w - 10).step_by(14) {
        let from_top = ((col / 14) & 1) == 0;
        if from_top {
            for y in 0..(h - 18) {
                if y % 29 != 14 {
                    mark_feature(w, h, col, y, &mut grid, &mut sites);
                }
            }
        } else {
            for y in 18..h {
                if y % 31 != 15 {
                    mark_feature(w, h, col, y, &mut grid, &mut sites);
                }
            }
        }
    }

    Scene {
        width: w,
        height: h,
        verify_voronoi: true,
        grid,
        sites,
    }
}

/// Scene 3: 192x192 concentric broken rings & lattice pillars.
fn build_concentric_rings() -> Scene {
    let w = 192usize;
    let h = 192usize;
    let mut grid = vec![INF_DIST; w * h];
    let mut sites = vec![NO_SITE; w * h];
    let cx = (w / 2) as isize;
    let cy = (h / 2) as isize;

    for y in 0..h {
        for x in 0..w {
            let dx = x as isize - cx;
            let dy = y as isize - cy;
            let r2 = dx * dx + dy * dy;
            let on_ring1 = (r2 >= 28 * 28 && r2 <= 29 * 29) && ((dx + dy) & 7) != 0;
            let on_ring2 = (r2 >= 56 * 56 && r2 <= 57 * 57) && ((dx - dy) & 15) >= 3;
            let on_ring3 = (r2 >= 82 * 82 && r2 <= 83 * 83) && (dx.abs() > 10 || dy > 0);
            let on_pillar = (x % 32 == 16) && (y % 32 == 16);
            if on_ring1 || on_ring2 || on_ring3 || on_pillar {
                mark_feature(w, h, x, y, &mut grid, &mut sites);
            }
        }
    }

    Scene {
        width: w,
        height: h,
        verify_voronoi: true,
        grid,
        sites,
    }
}

/// Scene 4: 128x96 continuous sampled-function cost field (generalized FH transform).
fn build_sampled_energy_field() -> Scene {
    let w = 128usize;
    let h = 96usize;
    let mut grid = vec![0.0f64; w * h];
    let sites = vec![NO_SITE; w * h];
    let mut rng = ChaCha8Rng::seed_from_u64(0x4645_4C5A_454E_0004);

    for y in 0..h {
        for x in 0..w {
            let idx = y * w + x;
            let rx = (x as isize - 64) as f64;
            let ry = (y as isize - 48) as f64;
            let wave = ((x * 7 + y * 13) & 31) as f64 * 1.5;
            let jitter = (rng.next_u32() & 255) as f64 * 0.25;
            let ridge = 0.35 * (rx * rx + ry * ry) + wave + jitter;
            grid[idx] = ridge;
        }
    }

    Scene {
        width: w,
        height: h,
        verify_voronoi: false,
        grid,
        sites,
    }
}

pub fn build_all_scenes() -> Vec<Scene> {
    vec![
        build_voronoi_scatter(),
        build_maze_corridors(),
        build_concentric_rings(),
        build_sampled_energy_field(),
    ]
}
