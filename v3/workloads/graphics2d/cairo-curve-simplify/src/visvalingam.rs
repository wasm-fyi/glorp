use glam::DVec2;
use ordered_float::OrderedFloat;
use std::cmp::Reverse;
use std::collections::BinaryHeap;

#[derive(Clone, Copy, Eq, PartialEq, Ord, PartialOrd)]
struct HeapEntry {
    area: OrderedFloat<f64>,
    idx: usize,
    stamp: u32,
}

#[inline]
fn triangle_area(a: DVec2, b: DVec2, c: DVec2) -> f64 {
    0.5 * ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)).abs()
}

pub struct VwResult {
    pub points: Vec<DVec2>,
    pub removed_count: usize,
    pub min_kept_area: f64,
}

/// Visvalingam-Whyatt effective-area polyline simplifier using a min-heap + doubly-linked ring
pub fn simplify_visvalingam(pts: &[DVec2], area_threshold: f64) -> VwResult {
    let n = pts.len();
    if n <= 2 {
        return VwResult {
            points: pts.to_vec(),
            removed_count: 0,
            min_kept_area: 0.0,
        };
    }

    let mut prev: Vec<usize> = (0..n).map(|i| i.saturating_sub(1)).collect();
    let mut next: Vec<usize> = (0..n).map(|i| if i + 1 < n { i + 1 } else { n - 1 }).collect();
    let mut alive = vec![true; n];
    let mut eff_area = vec![0.0f64; n];
    let mut stamp = vec![0u32; n];
    let mut heap: BinaryHeap<Reverse<HeapEntry>> = BinaryHeap::with_capacity(n);

    for i in 1..(n - 1) {
        let a = triangle_area(pts[i - 1], pts[i], pts[i + 1]);
        eff_area[i] = a;
        heap.push(Reverse(HeapEntry {
            area: OrderedFloat(a),
            idx: i,
            stamp: 0,
        }));
    }

    let mut max_removed_area = 0.0f64;
    let mut removed_count = 0usize;
    let mut remaining = n;

    while let Some(Reverse(top)) = heap.pop() {
        let i = top.idx;
        if !alive[i] || top.stamp != stamp[i] {
            continue;
        }
        if remaining <= 3 {
            break;
        }

        let effective = top.area.0.max(max_removed_area);
        if effective > area_threshold {
            eff_area[i] = effective;
            break;
        }

        max_removed_area = effective;
        alive[i] = false;
        removed_count += 1;
        remaining -= 1;

        let p = prev[i];
        let q = next[i];
        next[p] = q;
        prev[q] = p;

        if p > 0 && p < n - 1 && alive[p] {
            let a = triangle_area(pts[prev[p]], pts[p], pts[next[p]]).max(max_removed_area);
            eff_area[p] = a;
            stamp[p] += 1;
            heap.push(Reverse(HeapEntry {
                area: OrderedFloat(a),
                idx: p,
                stamp: stamp[p],
            }));
        }
        if q > 0 && q < n - 1 && alive[q] {
            let a = triangle_area(pts[prev[q]], pts[q], pts[next[q]]).max(max_removed_area);
            eff_area[q] = a;
            stamp[q] += 1;
            heap.push(Reverse(HeapEntry {
                area: OrderedFloat(a),
                idx: q,
                stamp: stamp[q],
            }));
        }
    }

    let mut out = Vec::with_capacity(remaining);
    let mut min_kept = f64::MAX;
    for i in 0..n {
        if alive[i] {
            out.push(pts[i]);
            if i > 0 && i < n - 1 && eff_area[i] < min_kept {
                min_kept = eff_area[i];
            }
        }
    }
    if min_kept == f64::MAX {
        min_kept = 0.0;
    }

    VwResult {
        points: out,
        removed_count,
        min_kept_area: min_kept,
    }
}
