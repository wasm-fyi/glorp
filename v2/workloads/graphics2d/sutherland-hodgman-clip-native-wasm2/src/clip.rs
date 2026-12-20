use crate::geom::{ClipRect, Point2D};
use libm::fabs;
use smallvec::SmallVec;

#[derive(Clone, Copy)]
enum ClipEdge {
    Left,
    Right,
    Bottom,
    Top,
}

#[inline(always)]
fn inside(p: Point2D, edge: ClipEdge, rect: ClipRect) -> bool {
    match edge {
        ClipEdge::Left => p.x >= rect.xmin,
        ClipEdge::Right => p.x <= rect.xmax,
        ClipEdge::Bottom => p.y >= rect.ymin,
        ClipEdge::Top => p.y <= rect.ymax,
    }
}

#[inline]
fn intersect(a: Point2D, b: Point2D, edge: ClipEdge, rect: ClipRect) -> Point2D {
    let dx = b.x - a.x;
    let dy = b.y - a.y;
    match edge {
        ClipEdge::Left => {
            let t = if fabs(dx) > 1e-12 { (rect.xmin - a.x) / dx } else { 0.0 };
            Point2D::new(rect.xmin, a.y + t * dy)
        }
        ClipEdge::Right => {
            let t = if fabs(dx) > 1e-12 { (rect.xmax - a.x) / dx } else { 0.0 };
            Point2D::new(rect.xmax, a.y + t * dy)
        }
        ClipEdge::Bottom => {
            let t = if fabs(dy) > 1e-12 { (rect.ymin - a.y) / dy } else { 0.0 };
            Point2D::new(a.x + t * dx, rect.ymin)
        }
        ClipEdge::Top => {
            let t = if fabs(dy) > 1e-12 { (rect.ymax - a.y) / dy } else { 0.0 };
            Point2D::new(a.x + t * dx, rect.ymax)
        }
    }
}

fn clip_against_edge(
    input: &[Point2D],
    output: &mut SmallVec<[Point2D; 64]>,
    edge: ClipEdge,
    rect: ClipRect,
) {
    output.clear();
    if input.is_empty() {
        return;
    }

    let mut s = input[input.len() - 1];
    let mut s_in = inside(s, edge, rect);

    for &e in input {
        let e_in = inside(e, edge, rect);
        if e_in {
            if !s_in {
                output.push(intersect(s, e, edge, rect));
            }
            output.push(e);
        } else if s_in {
            output.push(intersect(s, e, edge, rect));
        }
        s = e;
        s_in = e_in;
    }
}

/// Remove consecutive duplicate vertices emitted when corners lie directly on clip edges.
fn deduplicate_ring(ring: &mut SmallVec<[Point2D; 64]>) {
    if ring.len() < 2 {
        return;
    }
    let mut write = 0usize;
    for i in 0..ring.len() {
        let p = ring[i];
        if write == 0 || p.dist_sq(ring[write - 1]) > 1e-14 {
            ring[write] = p;
            write += 1;
        }
    }
    ring.truncate(write);
    if ring.len() > 1 && ring[0].dist_sq(ring[ring.len() - 1]) <= 1e-14 {
        ring.pop();
    }
    if ring.len() < 3 {
        ring.clear();
    }
}

/// Clip a closed polygon against an axis-aligned viewport using ping-pong buffers.
pub fn clip_polygon(subject: &[Point2D], rect: ClipRect) -> SmallVec<[Point2D; 64]> {
    let mut buf_a: SmallVec<[Point2D; 64]> = SmallVec::from_slice(subject);
    let mut buf_b: SmallVec<[Point2D; 64]> = SmallVec::new();

    let edges = [ClipEdge::Left, ClipEdge::Right, ClipEdge::Bottom, ClipEdge::Top];
    let mut use_a_as_src = true;

    for &edge in &edges {
        if use_a_as_src {
            clip_against_edge(&buf_a, &mut buf_b, edge, rect);
            if buf_b.is_empty() {
                return buf_b;
            }
        } else {
            clip_against_edge(&buf_b, &mut buf_a, edge, rect);
            if buf_a.is_empty() {
                return buf_a;
            }
        }
        use_a_as_src = !use_a_as_src;
    }

    let mut result = if use_a_as_src { buf_a } else { buf_b };
    deduplicate_ring(&mut result);
    result
}
