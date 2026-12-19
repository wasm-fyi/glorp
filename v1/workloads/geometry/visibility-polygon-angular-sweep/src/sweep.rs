use alloc::vec;
use alloc::vec::Vec;
use core::cmp::Ordering;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Vec2 {
    pub x: f64,
    pub y: f64,
}

impl Vec2 {
    #[inline]
    pub const fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }

    #[inline]
    pub fn sub(self, o: Self) -> Self {
        Self::new(self.x - o.x, self.y - o.y)
    }

    #[inline]
    pub fn add(self, o: Self) -> Self {
        Self::new(self.x + o.x, self.y + o.y)
    }

    #[inline]
    pub fn scale(self, s: f64) -> Self {
        Self::new(self.x * s, self.y * s)
    }

    #[inline]
    pub fn cross(self, o: Self) -> f64 {
        self.x * o.y - self.y * o.x
    }

    #[inline]
    pub fn dot(self, o: Self) -> f64 {
        self.x * o.x + self.y * o.y
    }

    #[inline]
    pub fn norm2(self) -> f64 {
        self.x * self.x + self.y * self.y
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Segment {
    pub a: Vec2,
    pub b: Vec2,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum EventKind {
    Exit = 0,
    Enter = 1,
}

#[derive(Clone, Copy, Debug)]
struct SweepEvent {
    dir: Vec2,
    seg_id: usize,
    kind: EventKind,
    is_end_2pi: bool,
}

#[inline]
fn half_plane_upper(v: Vec2) -> bool {
    v.y > 0.0 || (v.y == 0.0 && v.x >= 0.0)
}

fn cmp_polar_dir(a: Vec2, a_2pi: bool, b: Vec2, b_2pi: bool) -> Ordering {
    if a_2pi != b_2pi {
        return if a_2pi { Ordering::Greater } else { Ordering::Less };
    }
    let ua = half_plane_upper(a);
    let ub = half_plane_upper(b);
    if ua != ub {
        return if ua { Ordering::Less } else { Ordering::Greater };
    }
    let cr = a.cross(b);
    if cr > 1e-12 {
        Ordering::Less
    } else if cr < -1e-12 {
        Ordering::Greater
    } else {
        Ordering::Equal
    }
}

/// Ray parameter `t` where `dir * t` intersects segment `(s.a, s.b)`.
/// Returns `None` if parallel or behind.
#[inline]
fn ray_segment_param(dir: Vec2, s: Segment) -> Option<f64> {
    let ab = s.b.sub(s.a);
    let denom = dir.cross(ab);
    if denom.abs() < 1e-13 {
        return None;
    }
    let t = s.a.cross(ab) / denom;
    if t < 0.0 {
        None
    } else {
        Some(t)
    }
}

/// Compare two active segments along sweep direction `dir` (closer to origin first).
fn cmp_active_seg(s1: Segment, s2: Segment, dir: Vec2) -> Ordering {
    let t1 = ray_segment_param(dir, s1).unwrap_or(f64::INFINITY);
    let t2 = ray_segment_param(dir, s2).unwrap_or(f64::INFINITY);
    let diff = t1 - t2;
    if diff.abs() > 1e-9 * (1.0 + t1.abs() + t2.abs()) {
        return if diff < 0.0 {
            Ordering::Less
        } else {
            Ordering::Greater
        };
    }
    // Tie-break at shared endpoint by probing slightly ahead CCW (+perp)
    let ahead = Vec2::new(dir.x - dir.y * 1e-5, dir.y + dir.x * 1e-5);
    let a1 = ray_segment_param(ahead, s1).unwrap_or(f64::INFINITY);
    let a2 = ray_segment_param(ahead, s2).unwrap_or(f64::INFINITY);
    if a1 < a2 {
        Ordering::Less
    } else if a1 > a2 {
        Ordering::Greater
    } else {
        Ordering::Equal
    }
}

/// Indexed min-heap of active segment IDs ordered by `cmp_active_seg` along `cur_dir`.
struct ActiveSegHeap {
    heap: Vec<usize>,
    pos: Vec<usize>, // usize::MAX if absent
}

impl ActiveSegHeap {
    fn new(n_segs: usize) -> Self {
        Self {
            heap: Vec::with_capacity(64),
            pos: vec![usize::MAX; n_segs],
        }
    }

    #[inline]
    fn top(&self) -> Option<usize> {
        self.heap.first().copied()
    }

    fn swap_nodes(&mut self, i: usize, j: usize) {
        let si = self.heap[i];
        let sj = self.heap[j];
        self.heap[i] = sj;
        self.heap[j] = si;
        self.pos[si] = j;
        self.pos[sj] = i;
    }

    fn sift_up(&mut self, mut i: usize, segs: &[Segment], dir: Vec2) {
        while i > 0 {
            let p = (i - 1) >> 1;
            if cmp_active_seg(segs[self.heap[i]], segs[self.heap[p]], dir) == Ordering::Less {
                self.swap_nodes(i, p);
                i = p;
            } else {
                break;
            }
        }
    }

    fn sift_down(&mut self, mut i: usize, segs: &[Segment], dir: Vec2) {
        let len = self.heap.len();
        loop {
            let l = 2 * i + 1;
            if l >= len {
                break;
            }
            let r = l + 1;
            let mut best = l;
            if r < len
                && cmp_active_seg(segs[self.heap[r]], segs[self.heap[l]], dir) == Ordering::Less
            {
                best = r;
            }
            if cmp_active_seg(segs[self.heap[best]], segs[self.heap[i]], dir) == Ordering::Less {
                self.swap_nodes(i, best);
                i = best;
            } else {
                break;
            }
        }
    }

    fn insert(&mut self, seg_id: usize, segs: &[Segment], dir: Vec2) {
        if self.pos[seg_id] != usize::MAX {
            return;
        }
        let idx = self.heap.len();
        self.heap.push(seg_id);
        self.pos[seg_id] = idx;
        self.sift_up(idx, segs, dir);
    }

    fn remove(&mut self, seg_id: usize, segs: &[Segment], dir: Vec2) {
        let idx = self.pos[seg_id];
        if idx == usize::MAX {
            return;
        }
        let last = self.heap.len() - 1;
        self.pos[seg_id] = usize::MAX;
        if idx == last {
            self.heap.pop();
            return;
        }
        let moved = self.heap.pop().unwrap();
        self.heap[idx] = moved;
        self.pos[moved] = idx;
        self.sift_up(idx, segs, dir);
        self.sift_down(idx, segs, dir);
    }
}

/// Split segments crossing the +X ray (theta = 0) and orient all segments CCW around origin.
fn prepare_segments(origin: Vec2, input_segs: &[Segment]) -> Vec<Segment> {
    let mut out = Vec::with_capacity(input_segs.len() + 16);
    for &raw in input_segs {
        let mut a = raw.a.sub(origin);
        let mut b = raw.b.sub(origin);
        let cr = a.cross(b);
        if cr.abs() < 1e-11 {
            continue; // collinear with origin: zero angular span
        }
        if cr < 0.0 {
            core::mem::swap(&mut a, &mut b);
        }
        // Now a -> b goes strictly CCW around (0, 0).
        // If a is in lower half-plane (y < 0) and b is in upper half-plane (y >= 0),
        // the segment crosses the +X ray (y = 0, x > 0).
        let a_lower = a.y < 0.0;
        let b_upper_strict = b.y > 0.0;
        if a_lower && b_upper_strict {
            // Compute x where y = 0 on segment a..b
            let t = -a.y / (b.y - a.y);
            let x_int = a.x + t * (b.x - a.x);
            if x_int > 1e-11 {
                let split = Vec2::new(x_int, 0.0);
                out.push(Segment { a, b: split });
                out.push(Segment { a: split, b });
                continue;
            }
        }
        out.push(Segment { a, b });
    }
    out
}

#[inline]
fn push_unique_vertex(poly: &mut Vec<Vec2>, p: Vec2) {
    if let Some(&last) = poly.last() {
        if last.sub(p).norm2() < 1e-14 {
            return;
        }
    }
    poly.push(p);
}

/// Computes the exact 2D visibility polygon around `origin` from non-intersecting segments.
pub fn compute_visibility_polygon(origin: Vec2, input_segs: &[Segment]) -> Vec<Vec2> {
    let segs = prepare_segments(origin, input_segs);
    if segs.is_empty() {
        return Vec::new();
    }

    let mut events = Vec::with_capacity(segs.len() * 2);
    for (seg_id, &seg) in segs.iter().enumerate() {
        // Check if segment ends right on +X ray (y == 0, x > 0) from lower half-plane
        let end_on_pos_x = seg.b.y == 0.0 && seg.b.x > 0.0 && seg.a.y < 0.0;
        events.push(SweepEvent {
            dir: seg.a,
            seg_id,
            kind: EventKind::Enter,
            is_end_2pi: false,
        });
        events.push(SweepEvent {
            dir: seg.b,
            seg_id,
            kind: EventKind::Exit,
            is_end_2pi: end_on_pos_x,
        });
    }

    events.sort_by(|e1, e2| {
        cmp_polar_dir(e1.dir, e1.is_end_2pi, e2.dir, e2.is_end_2pi)
            .then_with(|| (e1.kind as u8).cmp(&(e2.kind as u8)))
            .then_with(|| e1.seg_id.cmp(&e2.seg_id))
    });

    let mut active = ActiveSegHeap::new(segs.len());
    let mut poly: Vec<Vec2> = Vec::with_capacity(segs.len());

    let mut i = 0;
    while i < events.len() {
        let g_dir = events[i].dir;
        let g_2pi = events[i].is_end_2pi;
        let mut j = i + 1;
        while j < events.len()
            && cmp_polar_dir(g_dir, g_2pi, events[j].dir, events[j].is_end_2pi) == Ordering::Equal
        {
            j += 1;
        }

        // Determine slightly-ahead probe direction for heap tie-breaking
        let prev_top = active.top();
        let prev_pt = prev_top.and_then(|sid| ray_segment_param(g_dir, segs[sid]).map(|t| g_dir.scale(t)));

        // Apply all Exit events at this angle, then Enter events
        let mut enter_batch: SmallVec<[usize; 8]> = SmallVec::new();
        for ev in &events[i..j] {
            match ev.kind {
                EventKind::Exit => active.remove(ev.seg_id, &segs, g_dir),
                EventKind::Enter => enter_batch.push(ev.seg_id),
            }
        }
        for seg_id in enter_batch {
            active.insert(seg_id, &segs, g_dir);
        }

        let curr_top = active.top();
        if prev_top != curr_top {
            if let Some(p_prev) = prev_pt {
                push_unique_vertex(&mut poly, p_prev.add(origin));
            }
            if let Some(cid) = curr_top {
                if let Some(t) = ray_segment_param(g_dir, segs[cid]) {
                    let p_curr = g_dir.scale(t);
                    push_unique_vertex(&mut poly, p_curr.add(origin));
                }
            }
        }

        i = j;
    }

    // Remove closing duplicate if first == last
    if poly.len() >= 2 && poly.first().unwrap().sub(*poly.last().unwrap()).norm2() < 1e-14 {
        poly.pop();
    }

    // Remove redundant collinear vertices introduced by splitting segments at +X ray
    if poly.len() >= 3 {
        let mut simplified = Vec::with_capacity(poly.len());
        let n = poly.len();
        for k in 0..n {
            let prev = poly[(k + n - 1) % n];
            let curr = poly[k];
            let next = poly[(k + 1) % n];
            let d1 = curr.sub(prev);
            let d2 = next.sub(curr);
            if d1.cross(d2).abs() < 1e-9 && d1.dot(d2) > 0.0 {
                continue;
            }
            simplified.push(curr);
        }
        if simplified.len() >= 3 {
            return simplified;
        }
    }
    poly
}

pub fn polygon_area(poly: &[Vec2]) -> f64 {
    if poly.len() < 3 {
        return 0.0;
    }
    let mut sum = 0.0;
    let mut prev = poly[poly.len() - 1];
    for &cur in poly {
        sum += prev.cross(cur);
        prev = cur;
    }
    (sum * 0.5).abs()
}

pub fn verify_star_shaped_ccw(origin: Vec2, poly: &[Vec2]) -> bool {
    if poly.len() < 3 {
        return false;
    }
    for i in 0..poly.len() {
        let a = poly[i].sub(origin);
        let b = poly[(i + 1) % poly.len()].sub(origin);
        if a.cross(b) < -1e-7 {
            return false;
        }
    }
    true
}
