use crate::arena::{CellType, TacticalArena};
use glam::Vec2;

/// Casts a DDA grid ray from `origin` toward `target` up to `max_dist`.
/// Returns `(hit_full, hit_half, first_hit_dist)` representing cover occlusion along the ray.
pub fn dda_los_occlusion(arena: &TacticalArena, origin: Vec2, target: Vec2) -> (bool, bool, f32) {
    let delta = target - origin;
    let total_dist = delta.length();
    if total_dist < 1e-4 {
        return (false, false, 0.0);
    }
    let dir = delta / total_dist;

    let mut map_x = origin.x.floor() as i32;
    let mut map_y = origin.y.floor() as i32;
    let target_x = target.x.floor() as i32;
    let target_y = target.y.floor() as i32;

    let delta_dist_x = if dir.x.abs() < 1e-6 {
        1e30
    } else {
        (1.0 / dir.x).abs()
    };
    let delta_dist_y = if dir.y.abs() < 1e-6 {
        1e30
    } else {
        (1.0 / dir.y).abs()
    };

    let (step_x, mut side_dist_x) = if dir.x < 0.0 {
        (-1, (origin.x - map_x as f32) * delta_dist_x)
    } else {
        (1, (map_x as f32 + 1.0 - origin.x) * delta_dist_x)
    };

    let (step_y, mut side_dist_y) = if dir.y < 0.0 {
        (-1, (origin.y - map_y as f32) * delta_dist_y)
    } else {
        (1, (map_y as f32 + 1.0 - origin.y) * delta_dist_y)
    };

    let mut hit_half = false;
    let mut first_half_dist = total_dist;

    for _ in 0..128 {
        let dist;
        if side_dist_x < side_dist_y {
            dist = side_dist_x;
            side_dist_x += delta_dist_x;
            map_x += step_x;
        } else {
            dist = side_dist_y;
            side_dist_y += delta_dist_y;
            map_y += step_y;
        }

        if dist >= total_dist || (map_x == target_x && map_y == target_y) {
            break;
        }

        match arena.cell(map_x, map_y) {
            CellType::FullCover => return (true, hit_half, dist),
            CellType::HalfCover => {
                if !hit_half {
                    hit_half = true;
                    first_half_dist = dist;
                }
            }
            CellType::Open => {}
        }
    }

    (false, hit_half, first_half_dist)
}

/// Computes a 16-sector directional cover mask around `pos` (radius 2.2 cells).
/// Bit `k` is set if cover blocks a ray along sector `k` within close tactical cover range.
pub fn compute_local_cover_mask(arena: &TacticalArena, pos: Vec2) -> (u16, u8) {
    let mut full_mask = 0u16;
    let mut half_count = 0u8;

    for sector in 0..16u16 {
        let angle = (sector as f32) * (std::f32::consts::TAU / 16.0);
        let dir = Vec2::new(angle.cos(), angle.sin());
        let probe = pos + dir * 2.15;
        let (hit_full, hit_half, hit_dist) = dda_los_occlusion(arena, pos, probe);
        if hit_full && hit_dist < 1.85 {
            full_mask |= 1u16 << sector;
        } else if hit_half && hit_dist < 1.65 {
            full_mask |= 1u16 << sector;
            half_count = half_count.saturating_add(1);
        }
    }
    (full_mask, half_count)
}

/// Checks firing-lane visibility: either direct clear LOS from `pos`, or leaning from
/// an adjacent open cell (1-tile sidestep) to establish an offensive firing lane.
pub fn compute_firing_lane_score(arena: &TacticalArena, pos: Vec2, threat_pos: Vec2) -> f32 {
    let (direct_full, direct_half, _) = dda_los_occlusion(arena, pos, threat_pos);
    if !direct_full {
        return if direct_half { 0.85 } else { 1.0 };
    }

    // Check lean-out positions (N, S, E, W) adjacent to cover
    let offsets = [
        Vec2::new(1.0, 0.0),
        Vec2::new(-1.0, 0.0),
        Vec2::new(0.0, 1.0),
        Vec2::new(0.0, -1.0),
    ];
    let mut best_lean = 0.0f32;
    for off in offsets {
        let p = pos + off;
        if arena.cell(p.x.floor() as i32, p.y.floor() as i32) == CellType::Open {
            let (full, half, _) = dda_los_occlusion(arena, p, threat_pos);
            if !full {
                let s = if half { 0.58 } else { 0.72 };
                if s > best_lean {
                    best_lean = s;
                }
            }
        }
    }
    best_lean
}
