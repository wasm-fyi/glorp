use glam::{Affine2, Vec2};
use smallvec::SmallVec;

use crate::gstate::{LineCap, LineJoin};

#[derive(Clone, Copy, Debug)]
pub enum PathCmd {
    MoveTo(Vec2),
    LineTo(Vec2),
    CubicTo(Vec2, Vec2, Vec2),
    Close,
}

#[derive(Clone, Debug, Default)]
pub struct PdfPath {
    pub cmds: Vec<PathCmd>,
    pub current: Option<Vec2>,
    pub start: Option<Vec2>,
}

impl PdfPath {
    pub fn clear(&mut self) {
        self.cmds.clear();
        self.current = None;
        self.start = None;
    }

    pub fn is_empty(&self) -> bool {
        self.cmds.is_empty()
    }

    pub fn move_to(&mut self, p: Vec2) {
        self.cmds.push(PathCmd::MoveTo(p));
        self.current = Some(p);
        self.start = Some(p);
    }

    pub fn line_to(&mut self, p: Vec2) {
        if self.current.is_none() {
            self.move_to(p);
        } else {
            self.cmds.push(PathCmd::LineTo(p));
            self.current = Some(p);
        }
    }

    pub fn curve_to(&mut self, p1: Vec2, p2: Vec2, p3: Vec2) {
        if self.current.is_none() {
            self.move_to(p1);
        }
        self.cmds.push(PathCmd::CubicTo(p1, p2, p3));
        self.current = Some(p3);
    }

    pub fn curve_v(&mut self, p2: Vec2, p3: Vec2) {
        let p1 = self.current.unwrap_or(p2);
        self.curve_to(p1, p2, p3);
    }

    pub fn curve_y(&mut self, p1: Vec2, p3: Vec2) {
        self.curve_to(p1, p3, p3);
    }

    pub fn close(&mut self) {
        if let Some(s) = self.start {
            self.cmds.push(PathCmd::Close);
            self.current = Some(s);
        }
    }

    pub fn rect(&mut self, x: f32, y: f32, w: f32, h: f32) {
        self.move_to(Vec2::new(x, y));
        self.line_to(Vec2::new(x + w, y));
        self.line_to(Vec2::new(x + w, y + h));
        self.line_to(Vec2::new(x, y + h));
        self.close();
    }
}

#[derive(Clone, Debug)]
pub struct Subpath {
    pub pts: Vec<Vec2>,
    pub closed: bool,
}

fn flatten_cubic(p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, tol_sq: f32, depth: u8, out: &mut Vec<Vec2>) {
    if depth >= 10 {
        out.push(p3);
        return;
    }
    let d = p3 - p0;
    let len_sq = d.length_squared();
    let (e1, e2) = if len_sq < 1e-8 {
        ((p1 - p0).length_squared(), (p2 - p0).length_squared())
    } else {
        let inv = 1.0 / len_sq;
        let c1 = (p1 - p0).perp_dot(d);
        let c2 = (p2 - p0).perp_dot(d);
        (c1 * c1 * inv, c2 * c2 * inv)
    };
    if e1 <= tol_sq && e2 <= tol_sq {
        out.push(p3);
        return;
    }
    let p01 = (p0 + p1) * 0.5;
    let p12 = (p1 + p2) * 0.5;
    let p23 = (p2 + p3) * 0.5;
    let p012 = (p01 + p12) * 0.5;
    let p123 = (p12 + p23) * 0.5;
    let p0123 = (p012 + p123) * 0.5;
    flatten_cubic(p0, p01, p012, p0123, tol_sq, depth + 1, out);
    flatten_cubic(p0123, p123, p23, p3, tol_sq, depth + 1, out);
}

pub fn flatten_path(path: &PdfPath, ctm: Affine2) -> Vec<Subpath> {
    let mut subs = Vec::new();
    let mut cur_pts: Vec<Vec2> = Vec::new();
    let mut cur_pt = Vec2::ZERO;
    let tol_sq = 0.0625; // 0.25 px flatness tolerance squared

    for &cmd in &path.cmds {
        match cmd {
            PathCmd::MoveTo(p) => {
                if cur_pts.len() >= 2 {
                    subs.push(Subpath {
                        pts: core::mem::take(&mut cur_pts),
                        closed: false,
                    });
                } else {
                    cur_pts.clear();
                }
                let tp = ctm.transform_point2(p);
                cur_pts.push(tp);
                cur_pt = tp;
            }
            PathCmd::LineTo(p) => {
                let tp = ctm.transform_point2(p);
                if (tp - cur_pt).length_squared() > 1e-6 {
                    cur_pts.push(tp);
                    cur_pt = tp;
                }
            }
            PathCmd::CubicTo(p1, p2, p3) => {
                let tp1 = ctm.transform_point2(p1);
                let tp2 = ctm.transform_point2(p2);
                let tp3 = ctm.transform_point2(p3);
                flatten_cubic(cur_pt, tp1, tp2, tp3, tol_sq, 0, &mut cur_pts);
                cur_pt = tp3;
            }
            PathCmd::Close => {
                if cur_pts.len() >= 2 {
                    subs.push(Subpath {
                        pts: core::mem::take(&mut cur_pts),
                        closed: true,
                    });
                } else {
                    cur_pts.clear();
                }
            }
        }
    }
    if cur_pts.len() >= 2 {
        subs.push(Subpath {
            pts: cur_pts,
            closed: false,
        });
    }
    subs
}

fn dash_subpath(sub: &Subpath, pattern: &[f32], phase: f32) -> Vec<Subpath> {
    if pattern.is_empty() {
        return vec![sub.clone()];
    }
    let total_pat: f32 = pattern.iter().copied().sum();
    if total_pat <= 1e-4 {
        return vec![sub.clone()];
    }

    let mut pts = sub.pts.clone();
    if sub.closed && pts.len() >= 2 && (pts[0] - *pts.last().unwrap()).length_squared() > 1e-6 {
        pts.push(pts[0]);
    }
    if pts.len() < 2 {
        return Vec::new();
    }

    let mut p = phase % total_pat;
    if p < 0.0 {
        p += total_pat;
    }
    let mut pat_idx = 0usize;
    let mut drawing = true;
    while p >= pattern[pat_idx] && pattern[pat_idx] > 0.0 {
        p -= pattern[pat_idx];
        pat_idx = (pat_idx + 1) % pattern.len();
        drawing = !drawing;
    }
    let mut rem_pat = (pattern[pat_idx] - p).max(0.01);

    let mut out = Vec::new();
    let mut cur_dash: Vec<Vec2> = Vec::new();
    if drawing {
        cur_dash.push(pts[0]);
    }

    for seg in pts.windows(2) {
        let mut a = seg[0];
        let b = seg[1];
        let mut seg_len = (b - a).length();
        while seg_len > 1e-5 {
            if rem_pat <= seg_len {
                let t = rem_pat / seg_len;
                let mid = a.lerp(b, t);
                if drawing {
                    cur_dash.push(mid);
                    if cur_dash.len() >= 2 {
                        out.push(Subpath {
                            pts: core::mem::take(&mut cur_dash),
                            closed: false,
                        });
                    } else {
                        cur_dash.clear();
                    }
                } else {
                    cur_dash.clear();
                    cur_dash.push(mid);
                }
                a = mid;
                seg_len -= rem_pat;
                pat_idx = (pat_idx + 1) % pattern.len();
                drawing = !drawing;
                rem_pat = pattern[pat_idx].max(0.01);
            } else {
                if drawing {
                    cur_dash.push(b);
                }
                rem_pat -= seg_len;
                seg_len = 0.0;
            }
        }
    }
    if drawing && cur_dash.len() >= 2 {
        out.push(Subpath {
            pts: cur_dash,
            closed: false,
        });
    }
    out
}

fn push_cap(poly: &mut Vec<Vec2>, p: Vec2, dir: Vec2, half_w: f32, cap: LineCap) {
    let n = Vec2::new(-dir.y, dir.x);
    match cap {
        LineCap::Butt => {
            poly.push(p + n * half_w);
            poly.push(p - n * half_w);
        }
        LineCap::Square => {
            let ext = p + dir * half_w;
            poly.push(ext + n * half_w);
            poly.push(ext - n * half_w);
        }
        LineCap::Round => {
            poly.push(p + n * half_w);
            let steps = 4;
            for i in 1..steps {
                let ang = core::f32::consts::PI * (i as f32) / (steps as f32);
                let c = ang.cos();
                let s = ang.sin();
                poly.push(p + (n * c + dir * s) * half_w);
            }
            poly.push(p - n * half_w);
        }
    }
}

pub fn stroke_to_fill_subpaths(
    subs: &[Subpath],
    half_w: f32,
    cap: LineCap,
    join: LineJoin,
    miter_limit: f32,
    dash_array: &SmallVec<[f32; 8]>,
    dash_phase: f32,
) -> Vec<Subpath> {
    let mut dashed = Vec::new();
    if dash_array.is_empty() {
        dashed.extend_from_slice(subs);
    } else {
        for s in subs {
            dashed.extend(dash_subpath(s, dash_array.as_slice(), dash_phase));
        }
    }

    let mut out = Vec::new();
    for s in &dashed {
        let mut pts = s.pts.clone();
        if s.closed && pts.len() >= 2 && (pts[0] - *pts.last().unwrap()).length_squared() > 1e-6 {
            pts.push(pts[0]);
        }
        if pts.len() < 2 {
            continue;
        }
        let n_pts = pts.len();
        let mut left = Vec::with_capacity(n_pts * 2);
        let mut right = Vec::with_capacity(n_pts * 2);

        for i in 0..(n_pts - 1) {
            let p0 = pts[i];
            let p1 = pts[i + 1];
            let d = p1 - p0;
            let len = d.length();
            if len < 1e-5 {
                continue;
            }
            let dir = d / len;
            let n = Vec2::new(-dir.y, dir.x);
            if left.is_empty() {
                if s.closed {
                    left.push(p0 + n * half_w);
                    right.push(p0 - n * half_w);
                } else {
                    // Start cap handled cleanly by joining left/right later
                    left.push(p0 + n * half_w);
                    right.push(p0 - n * half_w);
                }
            } else {
                // Join previous segment to current segment
                let prev_p = pts[i - 1];
                let pd = (p0 - prev_p).normalize_or_zero();
                let pn = Vec2::new(-pd.y, pd.x);
                let cross = pd.perp_dot(dir);
                let dot = pd.dot(dir);
                if dot > -0.99 && join == LineJoin::Miter {
                    let cos_half = ((1.0 + dot) * 0.5).max(1e-4);
                    let miter_ratio = 1.0 / cos_half.sqrt();
                    if miter_ratio <= miter_limit {
                        let miter_n = (pn + n).normalize_or_zero() * (half_w * miter_ratio);
                        if cross >= 0.0 {
                            left.push(p0 + miter_n);
                            right.push(p0 - pn * half_w);
                            right.push(p0 - n * half_w);
                        } else {
                            left.push(p0 + pn * half_w);
                            left.push(p0 + n * half_w);
                            right.push(p0 - miter_n);
                        }
                    } else {
                        left.push(p0 + pn * half_w);
                        left.push(p0 + n * half_w);
                        right.push(p0 - pn * half_w);
                        right.push(p0 - n * half_w);
                    }
                } else {
                    left.push(p0 + pn * half_w);
                    left.push(p0 + n * half_w);
                    right.push(p0 - pn * half_w);
                    right.push(p0 - n * half_w);
                }
            }
            left.push(p1 + n * half_w);
            right.push(p1 - n * half_w);
        }

        if left.is_empty() {
            continue;
        }

        let mut poly = Vec::with_capacity(left.len() + right.len() + 12);
        let first_dir = (pts[1] - pts[0]).normalize_or_zero();
        let last_dir = (pts[n_pts - 1] - pts[n_pts - 2]).normalize_or_zero();
        if !s.closed {
            push_cap(&mut poly, pts[0], -first_dir, half_w, cap);
        }
        poly.extend_from_slice(&left);
        if !s.closed {
            push_cap(&mut poly, pts[n_pts - 1], last_dir, half_w, cap);
        }
        for p in right.iter().rev() {
            poly.push(*p);
        }
        out.push(Subpath {
            pts: poly,
            closed: true,
        });
    }
    out
}
