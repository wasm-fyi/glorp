use std::collections::VecDeque;
use glam::Vec2;

use crate::spatial_grid::SpatialGrid;
use crate::tensor_field::{TensorField, DOMAIN_SIZE};

pub struct Streamline {
    pub pts: Vec<Vec2>,
    pub minor: bool,
}

#[inline]
fn in_bounds(p: Vec2) -> bool {
    p.x >= 1.5 && p.x <= DOMAIN_SIZE - 1.5 && p.y >= 1.5 && p.y <= DOMAIN_SIZE - 1.5
}

fn trace_direction(
    field: &TensorField,
    grid: &mut SpatialGrid,
    start: Vec2,
    init_dir: Vec2,
    d_test: f32,
    step_h: f32,
    minor: bool,
    stream_id: u32,
    min_tone: f32,
    max_steps: usize,
) -> Vec<Vec2> {
    let mut out = Vec::new();
    let mut cur = start;
    let mut dir = init_dir;

    for step in 0..max_steps {
        let Some((d1, tone)) = field.eigen_dir(cur, dir, minor) else {
            break;
        };
        if minor && tone < min_tone {
            break;
        }
        // RK2 midpoint step
        let mid = cur + d1 * (0.5 * step_h);
        if !in_bounds(mid) {
            break;
        }
        let Some((d2, _)) = field.eigen_dir(mid, d1, minor) else {
            break;
        };
        let next = cur + d2 * step_h;
        if !in_bounds(next) {
            break;
        }
        // Check proximity to other streamlines (and self once sufficiently far along arc)
        let ignore = if step < 5 { Some(stream_id) } else { None };
        if !grid.is_clear(next, d_test, ignore) {
            break;
        }
        out.push(next);
        grid.insert(next, stream_id);
        cur = next;
        dir = d2;
    }
    out
}

fn trace_streamline(
    field: &TensorField,
    grid: &mut SpatialGrid,
    seed: Vec2,
    d_test: f32,
    step_h: f32,
    minor: bool,
    stream_id: u32,
    min_tone: f32,
) -> Option<Streamline> {
    let Some((d_fwd, tone)) = field.eigen_dir(seed, Vec2::X, minor) else {
        return None;
    };
    if minor && tone < min_tone {
        return None;
    }
    if !grid.is_clear(seed, d_test, None) {
        return None;
    }
    grid.insert(seed, stream_id);

    let bwd = trace_direction(field, grid, seed, -d_fwd, d_test, step_h, minor, stream_id, min_tone, 140);
    let fwd = trace_direction(field, grid, seed, d_fwd, d_test, step_h, minor, stream_id, min_tone, 140);

    if bwd.len() + fwd.len() + 1 < 4 {
        return None;
    }

    let mut pts = Vec::with_capacity(bwd.len() + 1 + fwd.len());
    for &p in bwd.iter().rev() {
        pts.push(p);
    }
    pts.push(seed);
    pts.extend_from_slice(&fwd);
    Some(Streamline { pts, minor })
}

pub fn generate_jobard_lefer_hatching(
    field: &TensorField,
    d_sep: f32,
    d_test: f32,
    minor: bool,
    min_tone: f32,
) -> Vec<Streamline> {
    let step_h = d_sep * 0.42;
    let mut grid = SpatialGrid::new(d_sep);
    let mut lines = Vec::new();
    let mut queue = VecDeque::new();
    let mut next_id = 1u32;

    // Seed initial focal & grid anchors
    let anchors = [
        Vec2::new(50.0, 50.0),
        Vec2::new(22.0, 24.0),
        Vec2::new(78.0, 76.0),
        Vec2::new(20.0, 78.0),
        Vec2::new(80.0, 22.0),
    ];

    for &anchor in &anchors {
        if grid.is_clear(anchor, d_sep, None) {
            if let Some(sl) = trace_streamline(field, &mut grid, anchor, d_test, step_h, minor, next_id, min_tone) {
                next_id += 1;
                queue.push_back(lines.len());
                lines.push(sl);
            }
        }
    }

    while let Some(line_idx) = queue.pop_front() {
        if lines.len() >= 180 {
            break;
        }
        let n_pts = lines[line_idx].pts.len();
        let mut s = 1usize;
        while s + 1 < n_pts {
            let p = lines[line_idx].pts[s];
            let tangent = (lines[line_idx].pts[s + 1] - lines[line_idx].pts[s - 1]).normalize_or_zero();
            let normal = Vec2::new(-tangent.y, tangent.x);

            for sign in [-1.0f32, 1.0f32] {
                let cand = p + normal * (sign * d_sep * 1.04);
                if in_bounds(cand) && grid.is_clear(cand, d_sep * 0.92, None) {
                    if let Some(sl) = trace_streamline(field, &mut grid, cand, d_test, step_h, minor, next_id, min_tone) {
                        next_id += 1;
                        queue.push_back(lines.len());
                        lines.push(sl);
                    }
                }
            }
            s += 2;
        }
    }

    lines
}
