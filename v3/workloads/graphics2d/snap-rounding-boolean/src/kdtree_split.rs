use crate::exact_geom::{
    dot128, exact_intersection_hot_pixels, segment_intersects_hot_pixel, simd_cull_aabb4, IPoint,
    InputSegment,
};
use rustc_hash::FxHashSet;

#[derive(Clone, Copy, Debug)]
pub struct SnappedSegment {
    pub a: IPoint,
    pub b: IPoint,
    pub poly_id: u8,
    pub dir: i8,
}

struct KdNode {
    point: IPoint,
    min_x: i64,
    min_y: i64,
    max_x: i64,
    max_y: i64,
    left: i32,
    right: i32,
}

pub struct HotPixelKdTree {
    nodes: Vec<KdNode>,
    root: i32,
}

impl HotPixelKdTree {
    pub fn build(pts: &mut [IPoint]) -> Self {
        let mut tree = Self {
            nodes: Vec::with_capacity(pts.len()),
            root: -1,
        };
        if !pts.is_empty() {
            tree.root = tree.build_rec(pts, 0);
        }
        tree
    }

    fn build_rec(&mut self, pts: &mut [IPoint], depth: usize) -> i32 {
        if pts.is_empty() {
            return -1;
        }
        let axis = depth & 1;
        let mid = pts.len() / 2;
        pts.select_nth_unstable_by(mid, |a, b| {
            if axis == 0 {
                a.x.cmp(&b.x).then(a.y.cmp(&b.y))
            } else {
                a.y.cmp(&b.y).then(a.x.cmp(&b.x))
            }
        });

        let point = pts[mid];
        let (left_slice, rest) = pts.split_at_mut(mid);
        let right_slice = &mut rest[1..];

        let left = self.build_rec(left_slice, depth + 1);
        let right = self.build_rec(right_slice, depth + 1);

        let mut min_x = point.x;
        let mut min_y = point.y;
        let mut max_x = point.x;
        let mut max_y = point.y;

        for ch in [left, right] {
            if ch >= 0 {
                let cn = &self.nodes[ch as usize];
                min_x = min_x.min(cn.min_x);
                min_y = min_y.min(cn.min_y);
                max_x = max_x.max(cn.max_x);
                max_y = max_y.max(cn.max_y);
            }
        }

        let idx = self.nodes.len() as i32;
        self.nodes.push(KdNode {
            point,
            min_x,
            min_y,
            max_x,
            max_y,
            left,
            right,
        });
        idx
    }

    pub fn query_segment(&self, a: IPoint, b: IPoint, out: &mut Vec<IPoint>) {
        if self.root < 0 {
            return;
        }
        let s_min_x = a.x.min(b.x) - 1;
        let s_max_x = a.x.max(b.x) + 1;
        let s_min_y = a.y.min(b.y) - 1;
        let s_max_y = a.y.max(b.y) + 1;
        self.query_rec(self.root, a, b, s_min_x, s_min_y, s_max_x, s_max_y, out);
    }

    #[allow(clippy::too_many_arguments)]
    fn query_rec(
        &self,
        idx: i32,
        a: IPoint,
        b: IPoint,
        s_min_x: i64,
        s_min_y: i64,
        s_max_x: i64,
        s_max_y: i64,
        out: &mut Vec<IPoint>,
    ) {
        if idx < 0 {
            return;
        }
        let n = &self.nodes[idx as usize];
        if n.max_x < s_min_x || n.min_x > s_max_x || n.max_y < s_min_y || n.min_y > s_max_y {
            return;
        }
        if n.point.x >= s_min_x
            && n.point.x <= s_max_x
            && n.point.y >= s_min_y
            && n.point.y <= s_max_y
            && segment_intersects_hot_pixel(a, b, n.point)
        {
            out.push(n.point);
        }
        self.query_rec(n.left, a, b, s_min_x, s_min_y, s_max_x, s_max_y, out);
        self.query_rec(n.right, a, b, s_min_x, s_min_y, s_max_x, s_max_y, out);
    }
}

pub fn snap_round_segments(input: &[InputSegment]) -> (Vec<SnappedSegment>, usize) {
    let n = input.len();
    let mut min_x = Vec::with_capacity(n);
    let mut min_y = Vec::with_capacity(n);
    let mut max_x = Vec::with_capacity(n);
    let mut max_y = Vec::with_capacity(n);

    let mut hot_set: FxHashSet<IPoint> = FxHashSet::default();
    for s in input {
        hot_set.insert(s.a);
        hot_set.insert(s.b);
        min_x.push(s.a.x.min(s.b.x) as f32);
        min_y.push(s.a.y.min(s.b.y) as f32);
        max_x.push(s.a.x.max(s.b.x) as f32);
        max_y.push(s.a.y.max(s.b.y) as f32);
    }

    // Discover all intersection hot pixels with 4-wide relaxed-SIMD AABB culling
    let mut inter_pts = Vec::with_capacity(8);
    for i in 0..n {
        let si = &input[i];
        let qx0 = min_x[i];
        let qy0 = min_y[i];
        let qx1 = max_x[i];
        let qy1 = max_y[i];

        let mut j = i + 1;
        while j + 4 <= n {
            let mask = simd_cull_aabb4(
                qx0,
                qy0,
                qx1,
                qy1,
                [min_x[j], min_x[j + 1], min_x[j + 2], min_x[j + 3]],
                [min_y[j], min_y[j + 1], min_y[j + 2], min_y[j + 3]],
                [max_x[j], max_x[j + 1], max_x[j + 2], max_x[j + 3]],
                [max_y[j], max_y[j + 1], max_y[j + 2], max_y[j + 3]],
            );
            if mask != 0 {
                for k in 0..4 {
                    if (mask & (1 << k)) != 0 {
                        let sj = &input[j + k];
                        inter_pts.clear();
                        exact_intersection_hot_pixels(si.a, si.b, sj.a, sj.b, &mut inter_pts);
                        for hp in &inter_pts {
                            hot_set.insert(*hp);
                        }
                    }
                }
            }
            j += 4;
        }
        while j < n {
            let sj = &input[j];
            inter_pts.clear();
            exact_intersection_hot_pixels(si.a, si.b, sj.a, sj.b, &mut inter_pts);
            for hp in &inter_pts {
                hot_set.insert(*hp);
            }
            j += 1;
        }
    }

    let mut hot_pixels: Vec<IPoint> = hot_set.into_iter().collect();
    let num_hot_pixels = hot_pixels.len();
    let kd = HotPixelKdTree::build(&mut hot_pixels);

    // Split every input segment along all hot pixels whose unit squares it intersects
    let mut snapped = Vec::with_capacity(n * 2);
    let mut hits = Vec::with_capacity(16);

    for s in input {
        if s.a == s.b {
            continue;
        }
        hits.clear();
        kd.query_segment(s.a, s.b, &mut hits);
        let dx = s.b.x - s.a.x;
        let dy = s.b.y - s.a.y;
        hits.sort_by(|u, v| {
            let du = dot128(u.x - s.a.x, u.y - s.a.y, dx, dy);
            let dv = dot128(v.x - s.a.x, v.y - s.a.y, dx, dy);
            du.cmp(&dv).then(u.cmp(v))
        });
        hits.dedup();

        // Ensure endpoints are included and emit consecutive non-degenerate integer sub-segments
        if hits.is_empty() {
            snapped.push(SnappedSegment {
                a: s.a,
                b: s.b,
                poly_id: s.poly_id,
                dir: s.dir,
            });
            continue;
        }

        let mut chain = Vec::with_capacity(hits.len() + 2);
        if hits[0] != s.a {
            chain.push(s.a);
        }
        for &hp in &hits {
            if chain.last().copied() != Some(hp) {
                chain.push(hp);
            }
        }
        if chain.last().copied() != Some(s.b) {
            chain.push(s.b);
        }

        for w in chain.windows(2) {
            if w[0] != w[1] {
                snapped.push(SnappedSegment {
                    a: w[0],
                    b: w[1],
                    poly_id: s.poly_id,
                    dir: s.dir,
                });
            }
        }
    }

    (snapped, num_hot_pixels)
}
