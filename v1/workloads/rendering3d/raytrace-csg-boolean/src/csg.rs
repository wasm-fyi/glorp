use alloc::vec::Vec;
use libm::{fabsf, sqrtf};
use nalgebra::{Rotation3, Vector3};

pub type Vec3 = Vector3<f32>;

pub const MAX_INTERVALS: usize = 16;
const EPS: f32 = 1e-5;

#[derive(Clone, Copy)]
pub struct Ray {
    pub orig: Vec3,
    pub dir: Vec3,
}

#[derive(Clone, Copy)]
pub struct Interval {
    pub t_enter: f32,
    pub t_exit: f32,
    pub n_enter: Vec3,
    pub n_exit: Vec3,
    pub mat_enter: u8,
    pub mat_exit: u8,
}

impl Interval {
    #[inline]
    pub fn empty() -> Self {
        Self {
            t_enter: 0.0,
            t_exit: 0.0,
            n_enter: Vec3::new(0.0, 1.0, 0.0),
            n_exit: Vec3::new(0.0, 1.0, 0.0),
            mat_enter: 0,
            mat_exit: 0,
        }
    }
}

#[derive(Clone, Copy)]
pub struct IntervalList {
    pub items: [Interval; MAX_INTERVALS],
    pub len: usize,
}

impl IntervalList {
    #[inline]
    pub fn new() -> Self {
        Self {
            items: [Interval::empty(); MAX_INTERVALS],
            len: 0,
        }
    }

    #[inline]
    pub fn push(&mut self, iv: Interval) {
        if iv.t_exit > iv.t_enter + EPS && self.len < MAX_INTERVALS {
            self.items[self.len] = iv;
            self.len += 1;
        }
    }
}

#[derive(Clone, Copy)]
pub enum Primitive {
    Sphere {
        center: Vec3,
        radius: f32,
        mat: u8,
    },
    OrientedBox {
        center: Vec3,
        axes: [Vec3; 3],
        half: Vec3,
        mat: u8,
    },
    CappedCylinder {
        center: Vec3,
        axis: Vec3,
        radius: f32,
        half_len: f32,
        mat: u8,
    },
}

#[derive(Clone, Copy)]
pub enum CsgNode {
    Leaf(Primitive),
    Union(usize, usize),
    Intersect(usize, usize),
    Subtract(usize, usize),
}

pub fn make_oriented_box(center: Vec3, rx: f32, ry: f32, rz: f32, half: Vec3, mat: u8) -> Primitive {
    let rot = Rotation3::from_euler_angles(rx, ry, rz);
    let m = rot.matrix();
    Primitive::OrientedBox {
        center,
        axes: [
            Vec3::new(m[(0, 0)], m[(1, 0)], m[(2, 0)]),
            Vec3::new(m[(0, 1)], m[(1, 1)], m[(2, 1)]),
            Vec3::new(m[(0, 2)], m[(1, 2)], m[(2, 2)]),
        ],
        half,
        mat,
    }
}

fn intersect_primitive(prim: &Primitive, ray: &Ray) -> IntervalList {
    let mut out = IntervalList::new();
    match *prim {
        Primitive::Sphere { center, radius, mat } => {
            let oc = ray.orig - center;
            let b = oc.dot(&ray.dir);
            let c = oc.dot(&oc) - radius * radius;
            let disc = b * b - c;
            if disc <= 0.0 {
                return out;
            }
            let s = sqrtf(disc);
            let t0 = -b - s;
            let t1 = -b + s;
            let inv_r = 1.0 / radius;
            let n0 = (oc + ray.dir * t0) * inv_r;
            let n1 = (oc + ray.dir * t1) * inv_r;
            out.push(Interval {
                t_enter: t0,
                t_exit: t1,
                n_enter: n0,
                n_exit: n1,
                mat_enter: mat,
                mat_exit: mat,
            });
        }
        Primitive::OrientedBox {
            center,
            axes,
            half,
            mat,
        } => {
            let d_oc = ray.orig - center;
            let ro_l = Vec3::new(d_oc.dot(&axes[0]), d_oc.dot(&axes[1]), d_oc.dot(&axes[2]));
            let rd_l = Vec3::new(
                ray.dir.dot(&axes[0]),
                ray.dir.dot(&axes[1]),
                ray.dir.dot(&axes[2]),
            );

            let mut t_min = -1e20_f32;
            let mut t_max = 1e20_f32;
            let mut n_min = Vec3::zeros();
            let mut n_max = Vec3::zeros();

            for i in 0..3 {
                let d_i = rd_l[i];
                let o_i = ro_l[i];
                let h_i = half[i];
                if fabsf(d_i) < 1e-8 {
                    if o_i < -h_i || o_i > h_i {
                        return out;
                    }
                } else {
                    let inv = 1.0 / d_i;
                    let mut t1 = (-h_i - o_i) * inv;
                    let mut t2 = (h_i - o_i) * inv;
                    let mut n1 = -axes[i];
                    let mut n2 = axes[i];
                    if t1 > t2 {
                        core::mem::swap(&mut t1, &mut t2);
                        core::mem::swap(&mut n1, &mut n2);
                    }
                    if t1 > t_min {
                        t_min = t1;
                        n_min = n1;
                    }
                    if t2 < t_max {
                        t_max = t2;
                        n_max = n2;
                    }
                    if t_min >= t_max {
                        return out;
                    }
                }
            }
            out.push(Interval {
                t_enter: t_min,
                t_exit: t_max,
                n_enter: n_min,
                n_exit: n_max,
                mat_enter: mat,
                mat_exit: mat,
            });
        }
        Primitive::CappedCylinder {
            center,
            axis,
            radius,
            half_len,
            mat,
        } => {
            let ca = axis.normalize();
            let oc = ray.orig - center;
            let rd_par = ray.dir.dot(&ca);
            let oc_par = oc.dot(&ca);

            let rd_perp = ray.dir - ca * rd_par;
            let oc_perp = oc - ca * oc_par;

            let a = rd_perp.dot(&rd_perp);
            let b = oc_perp.dot(&rd_perp);
            let c = oc_perp.dot(&oc_perp) - radius * radius;

            let mut t_side_0 = -1e20_f32;
            let mut t_side_1 = 1e20_f32;

            if a < 1e-8 {
                if c >= 0.0 {
                    return out;
                }
            } else {
                let disc = b * b - a * c;
                if disc <= 0.0 {
                    return out;
                }
                let s = sqrtf(disc);
                t_side_0 = (-b - s) / a;
                t_side_1 = (-b + s) / a;
            }

            let mut t_cap_0 = -1e20_f32;
            let mut t_cap_1 = 1e20_f32;
            let mut cap_n0 = -ca;
            let mut cap_n1 = ca;

            if fabsf(rd_par) < 1e-8 {
                if fabsf(oc_par) > half_len {
                    return out;
                }
            } else {
                let inv = 1.0 / rd_par;
                t_cap_0 = (-half_len - oc_par) * inv;
                t_cap_1 = (half_len - oc_par) * inv;
                if t_cap_0 > t_cap_1 {
                    core::mem::swap(&mut t_cap_0, &mut t_cap_1);
                    core::mem::swap(&mut cap_n0, &mut cap_n1);
                }
            }

            let t_enter = if t_side_0 > t_cap_0 { t_side_0 } else { t_cap_0 };
            let t_exit = if t_side_1 < t_cap_1 { t_side_1 } else { t_cap_1 };
            if t_exit <= t_enter + EPS {
                return out;
            }

            let inv_r = 1.0 / radius;
            let n_enter = if t_side_0 > t_cap_0 {
                (oc_perp + rd_perp * t_enter) * inv_r
            } else {
                cap_n0
            };
            let n_exit = if t_side_1 < t_cap_1 {
                (oc_perp + rd_perp * t_exit) * inv_r
            } else {
                cap_n1
            };

            out.push(Interval {
                t_enter,
                t_exit,
                n_enter: n_enter.normalize(),
                n_exit: n_exit.normalize(),
                mat_enter: mat,
                mat_exit: mat,
            });
        }
    }
    out
}

pub fn merge_union(a: &IntervalList, b: &IntervalList) -> IntervalList {
    let mut out = IntervalList::new();
    let mut i = 0;
    let mut j = 0;

    let mut has_cur = false;
    let mut cur = Interval::empty();

    while i < a.len || j < b.len {
        let next = if j >= b.len || (i < a.len && a.items[i].t_enter <= b.items[j].t_enter) {
            let v = a.items[i];
            i += 1;
            v
        } else {
            let v = b.items[j];
            j += 1;
            v
        };

        if !has_cur {
            cur = next;
            has_cur = true;
        } else if next.t_enter <= cur.t_exit + EPS {
            if next.t_exit > cur.t_exit {
                cur.t_exit = next.t_exit;
                cur.n_exit = next.n_exit;
                cur.mat_exit = next.mat_exit;
            }
        } else {
            out.push(cur);
            cur = next;
        }
    }

    if has_cur {
        out.push(cur);
    }
    out
}

pub fn merge_intersect(a: &IntervalList, b: &IntervalList) -> IntervalList {
    let mut out = IntervalList::new();
    let mut i = 0;
    let mut j = 0;

    while i < a.len && j < b.len {
        let ia = &a.items[i];
        let ib = &b.items[j];

        let (t0, n0, m0) = if ia.t_enter >= ib.t_enter {
            (ia.t_enter, ia.n_enter, ia.mat_enter)
        } else {
            (ib.t_enter, ib.n_enter, ib.mat_enter)
        };
        let (t1, n1, m1) = if ia.t_exit <= ib.t_exit {
            (ia.t_exit, ia.n_exit, ia.mat_exit)
        } else {
            (ib.t_exit, ib.n_exit, ib.mat_exit)
        };

        if t1 > t0 + EPS {
            out.push(Interval {
                t_enter: t0,
                t_exit: t1,
                n_enter: n0,
                n_exit: n1,
                mat_enter: m0,
                mat_exit: m1,
            });
        }

        if ia.t_exit < ib.t_exit {
            i += 1;
        } else {
            j += 1;
        }
    }
    out
}

pub fn merge_subtract(a: &IntervalList, b: &IntervalList) -> IntervalList {
    let mut out = IntervalList::new();
    let mut j = 0;

    for i in 0..a.len {
        let mut cur = a.items[i];
        while j < b.len && b.items[j].t_exit <= cur.t_enter + EPS {
            j += 1;
        }

        let mut k = j;
        let mut consumed = false;
        while k < b.len {
            let ib = &b.items[k];
            if ib.t_enter >= cur.t_exit - EPS {
                break;
            }
            if ib.t_enter > cur.t_enter + EPS {
                out.push(Interval {
                    t_enter: cur.t_enter,
                    t_exit: ib.t_enter,
                    n_enter: cur.n_enter,
                    n_exit: -ib.n_enter,
                    mat_enter: cur.mat_enter,
                    mat_exit: ib.mat_enter,
                });
            }
            if ib.t_exit < cur.t_exit - EPS {
                cur.t_enter = ib.t_exit;
                cur.n_enter = -ib.n_exit;
                cur.mat_enter = ib.mat_exit;
                k += 1;
            } else {
                consumed = true;
                break;
            }
        }
        if !consumed && cur.t_exit > cur.t_enter + EPS {
            out.push(cur);
        }
    }
    out
}

pub fn eval_csg(nodes: &[CsgNode], idx: usize, ray: &Ray) -> IntervalList {
    match nodes[idx] {
        CsgNode::Leaf(ref prim) => intersect_primitive(prim, ray),
        CsgNode::Union(l, r) => {
            let il = eval_csg(nodes, l, ray);
            let ir = eval_csg(nodes, r, ray);
            merge_union(&il, &ir)
        }
        CsgNode::Intersect(l, r) => {
            let il = eval_csg(nodes, l, ray);
            if il.len == 0 {
                return il;
            }
            let ir = eval_csg(nodes, r, ray);
            merge_intersect(&il, &ir)
        }
        CsgNode::Subtract(l, r) => {
            let il = eval_csg(nodes, l, ray);
            if il.len == 0 {
                return il;
            }
            let ir = eval_csg(nodes, r, ray);
            if ir.len == 0 {
                return il;
            }
            merge_subtract(&il, &ir)
        }
    }
}

pub struct Scene {
    pub nodes: Vec<CsgNode>,
    pub root: usize,
}

pub fn build_csg_scene() -> Scene {
    let mut nodes = Vec::new();

    // 1. Central mechanical CSG manifold: (RoundedBox = Box ∩ Sphere) \ (3 orthogonal Cylinders)
    let box_center = Vec3::new(0.0, 0.0, 0.0);
    let n_box = nodes.len();
    nodes.push(CsgNode::Leaf(make_oriented_box(
        box_center,
        0.22,
        0.48,
        0.12,
        Vec3::new(0.86, 0.86, 0.86),
        1,
    )));
    let n_sph = nodes.len();
    nodes.push(CsgNode::Leaf(Primitive::Sphere {
        center: box_center,
        radius: 1.12,
        mat: 2,
    }));
    let n_rounded = nodes.len();
    nodes.push(CsgNode::Intersect(n_box, n_sph));

    let n_cx = nodes.len();
    nodes.push(CsgNode::Leaf(Primitive::CappedCylinder {
        center: box_center,
        axis: Vec3::new(1.0, 0.25, 0.1),
        radius: 0.44,
        half_len: 1.4,
        mat: 3,
    }));
    let n_cy = nodes.len();
    nodes.push(CsgNode::Leaf(Primitive::CappedCylinder {
        center: box_center,
        axis: Vec3::new(-0.15, 1.0, 0.2),
        radius: 0.44,
        half_len: 1.4,
        mat: 3,
    }));
    let n_cz = nodes.len();
    nodes.push(CsgNode::Leaf(Primitive::CappedCylinder {
        center: box_center,
        axis: Vec3::new(0.1, -0.2, 1.0),
        radius: 0.44,
        half_len: 1.4,
        mat: 3,
    }));
    let n_cxy = nodes.len();
    nodes.push(CsgNode::Union(n_cx, n_cy));
    let n_bores = nodes.len();
    nodes.push(CsgNode::Union(n_cxy, n_cz));
    let n_hero = nodes.len();
    nodes.push(CsgNode::Subtract(n_rounded, n_bores));

    // 2. Left crescent sphere: Sphere \ offset Sphere
    let n_cres_a = nodes.len();
    nodes.push(CsgNode::Leaf(Primitive::Sphere {
        center: Vec3::new(-2.05, 0.15, 0.45),
        radius: 0.78,
        mat: 4,
    }));
    let n_cres_b = nodes.len();
    nodes.push(CsgNode::Leaf(Primitive::Sphere {
        center: Vec3::new(-1.55, 0.35, 0.05),
        radius: 0.68,
        mat: 5,
    }));
    let n_crescent = nodes.len();
    nodes.push(CsgNode::Subtract(n_cres_a, n_cres_b));

    // 3. Right CSG arch: Box \ Cylinder
    let n_arch_b = nodes.len();
    nodes.push(CsgNode::Leaf(make_oriented_box(
        Vec3::new(2.05, -0.1, 0.4),
        0.0,
        -0.35,
        0.0,
        Vec3::new(0.62, 0.75, 0.55),
        6,
    )));
    let n_arch_cut = nodes.len();
    nodes.push(CsgNode::Leaf(Primitive::CappedCylinder {
        center: Vec3::new(2.05, -0.38, 0.4),
        axis: Vec3::new(0.34, 0.0, 0.94),
        radius: 0.38,
        half_len: 1.0,
        mat: 3,
    }));
    let n_arch = nodes.len();
    nodes.push(CsgNode::Subtract(n_arch_b, n_arch_cut));

    let n_pair = nodes.len();
    nodes.push(CsgNode::Union(n_hero, n_crescent));
    let root = nodes.len();
    nodes.push(CsgNode::Union(n_pair, n_arch));

    Scene { nodes, root }
}
