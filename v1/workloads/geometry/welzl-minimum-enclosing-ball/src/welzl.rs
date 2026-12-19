use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::RngCore;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Vec3 {
    pub x: f64,
    pub y: f64,
    pub z: f64,
}

impl Vec3 {
    #[inline]
    pub const fn new(x: f64, y: f64, z: f64) -> Self {
        Self { x, y, z }
    }

    #[inline]
    pub fn add(self, o: Self) -> Self {
        Self::new(self.x + o.x, self.y + o.y, self.z + o.z)
    }

    #[inline]
    pub fn sub(self, o: Self) -> Self {
        Self::new(self.x - o.x, self.y - o.y, self.z - o.z)
    }

    #[inline]
    pub fn scale(self, s: f64) -> Self {
        Self::new(self.x * s, self.y * s, self.z * s)
    }

    #[inline]
    pub fn dot(self, o: Self) -> f64 {
        self.x * o.x + self.y * o.y + self.z * o.z
    }

    #[inline]
    pub fn cross(self, o: Self) -> Self {
        Self::new(
            self.y * o.z - self.z * o.y,
            self.z * o.x - self.x * o.z,
            self.x * o.y - self.y * o.x,
        )
    }

    #[inline]
    pub fn norm2(self) -> f64 {
        self.dot(self)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Sphere {
    pub center: Vec3,
    pub r2: f64,
}

impl Sphere {
    #[inline]
    pub fn empty() -> Self {
        Self {
            center: Vec3::new(0.0, 0.0, 0.0),
            r2: -1.0,
        }
    }

    #[inline]
    pub fn contains(self, p: Vec3) -> bool {
        if self.r2 < 0.0 {
            return false;
        }
        let eps = 1e-10 * (1.0 + self.r2);
        p.sub(self.center).norm2() <= self.r2 + eps
    }

    #[inline]
    pub fn radius(self) -> f64 {
        if self.r2 <= 0.0 {
            0.0
        } else {
            libm::sqrt(self.r2)
        }
    }
}

#[inline]
fn sphere_1(a: Vec3) -> Sphere {
    Sphere { center: a, r2: 0.0 }
}

#[inline]
fn sphere_2(a: Vec3, b: Vec3) -> Sphere {
    let center = a.add(b).scale(0.5);
    let r2 = a.sub(center).norm2();
    Sphere { center, r2 }
}

fn circumsphere_3(a: Vec3, b: Vec3, c: Vec3) -> Option<Sphere> {
    let u = b.sub(a);
    let v = c.sub(a);
    let n = u.cross(v);
    let denom = 2.0 * n.norm2();
    if denom < 1e-18 {
        return None;
    }
    let u2 = u.norm2();
    let v2 = v.norm2();
    let rel = v.scale(u2).sub(u.scale(v2)).cross(n).scale(1.0 / denom);
    let center = a.add(rel);
    let r2 = rel.norm2();
    Some(Sphere { center, r2 })
}

fn sphere_3(a: Vec3, b: Vec3, c: Vec3) -> Sphere {
    // Check if any 2-point diametral ball already encloses all 3 points
    let candidates = [sphere_2(a, b), sphere_2(a, c), sphere_2(b, c)];
    let mut best: Option<Sphere> = None;
    for s in candidates {
        if s.contains(a) && s.contains(b) && s.contains(c) {
            if best.map_or(true, |cur| s.r2 < cur.r2) {
                best = Some(s);
            }
        }
    }
    if let Some(s) = best {
        return s;
    }
    circumsphere_3(a, b, c).unwrap_or(candidates[0])
}

fn circumsphere_4(a: Vec3, b: Vec3, c: Vec3, d: Vec3) -> Option<Sphere> {
    let p1 = b.sub(a);
    let p2 = c.sub(a);
    let p3 = d.sub(a);

    // Solve 2 * [p1; p2; p3] * u = [|p1|^2; |p2|^2; |p3|^2]
    let c23 = p2.cross(p3);
    let c31 = p3.cross(p1);
    let c12 = p1.cross(p2);

    let det = p1.dot(c23);
    if det.abs() < 1e-14 {
        return None;
    }

    let num = c23
        .scale(p1.norm2())
        .add(c31.scale(p2.norm2()))
        .add(c12.scale(p3.norm2()));
    let rel = num.scale(0.5 / det);
    let center = a.add(rel);
    let r2 = rel.norm2();
    Some(Sphere { center, r2 })
}

fn sphere_4(a: Vec3, b: Vec3, c: Vec3, d: Vec3) -> Sphere {
    let pts = [a, b, c, d];
    let mut best: Option<Sphere> = None;

    // 2-point subsets
    for i in 0..4 {
        for j in (i + 1)..4 {
            let s = sphere_2(pts[i], pts[j]);
            if pts.iter().all(|&p| s.contains(p)) && best.map_or(true, |cur| s.r2 < cur.r2) {
                best = Some(s);
            }
        }
    }
    // 3-point subsets
    for skip in 0..4 {
        let mut tri = [Vec3::new(0.0, 0.0, 0.0); 3];
        let mut k = 0;
        for i in 0..4 {
            if i != skip {
                tri[k] = pts[i];
                k += 1;
            }
        }
        if let Some(s) = circumsphere_3(tri[0], tri[1], tri[2]) {
            if pts.iter().all(|&p| s.contains(p)) && best.map_or(true, |cur| s.r2 < cur.r2) {
                best = Some(s);
            }
        }
    }
    if let Some(s) = best {
        return s;
    }
    circumsphere_4(a, b, c, d).unwrap_or_else(|| sphere_3(a, b, c))
}

fn trivial_ball(r: &[Vec3]) -> Sphere {
    match r.len() {
        0 => Sphere::empty(),
        1 => sphere_1(r[0]),
        2 => sphere_2(r[0], r[1]),
        3 => sphere_3(r[0], r[1], r[2]),
        _ => sphere_4(r[0], r[1], r[2], r[3]),
    }
}

/// Iterative bounded-basis Welzl algorithm (O(1) stack, expected O(n) time).
fn welzl_with_basis(pts: &[Vec3], basis: &mut SmallVec<[Vec3; 4]>) -> Sphere {
    let mut ball = trivial_ball(basis);
    if basis.len() == 4 {
        return ball;
    }
    for (i, &p) in pts.iter().enumerate() {
        if !ball.contains(p) {
            basis.push(p);
            ball = welzl_with_basis(&pts[..i], basis);
            basis.pop();
        }
    }
    ball
}

pub fn minimum_enclosing_ball(pts: &mut [Vec3], rng: &mut ChaCha8Rng) -> (Sphere, usize) {
    if pts.is_empty() {
        return (Sphere::empty(), 0);
    }
    // Fisher-Yates shuffle for expected O(n) runtime regardless of input order
    let n = pts.len();
    for i in (1..n).rev() {
        let j = (rng.next_u32() as usize) % (i + 1);
        pts.swap(i, j);
    }

    let mut basis: SmallVec<[Vec3; 4]> = SmallVec::new();
    let ball = welzl_with_basis(pts, &mut basis);

    // Count exact boundary support points
    let tol = 1e-7 * (1.0 + ball.r2);
    let mut support = 0usize;
    for &p in pts.iter() {
        let d2 = p.sub(ball.center).norm2();
        if (d2 - ball.r2).abs() <= tol {
            support += 1;
        }
    }
    (ball, support)
}
