use glam::Vec3;

pub const PI: f32 = core::f32::consts::PI;
pub const TWO_PI: f32 = 2.0 * PI;
pub const INV_PI: f32 = core::f32::consts::FRAC_1_PI;

#[inline]
pub fn f32_sqrt(x: f32) -> f32 {
    if x <= 0.0 {
        0.0
    } else {
        #[cfg(target_arch = "wasm32")]
        {
            use core::arch::wasm32::*;
            let v = f32x4_splat(x);
            f32x4_extract_lane::<0>(f32x4_sqrt(v))
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            libm::sqrtf(x)
        }
    }
}

#[inline]
pub fn f32_sin_cos(x: f32) -> (f32, f32) {
    // Deterministic Cody-Waite range reduction + minimax polynomial for sin/cos
    let k = (x * (2.0 * INV_PI) + if x >= 0.0 { 0.5 } else { -0.5 }) as i32;
    let kf = k as f32;
    let r = x - kf * (PI * 0.5);
    let r2 = r * r;

    // sin(r) on [-pi/4, pi/4]
    let s = r * (1.0 + r2 * (-0.16666667 + r2 * (0.008333331 - r2 * 0.000198409)));
    // cos(r) on [-pi/4, pi/4]
    let c = 1.0 + r2 * (-0.5 + r2 * (0.041666664 - r2 * 0.0013888397));

    match k & 3 {
        0 => (s, c),
        1 => (c, -s),
        2 => (-s, -c),
        _ => (-c, s),
    }
}

#[inline]
pub fn f32_atan2(y: f32, x: f32) -> f32 {
    if x == 0.0 && y == 0.0 {
        return 0.0;
    }
    let ax = x.abs();
    let ay = y.abs();
    let (mn, mx) = if ax < ay { (ax, ay) } else { (ay, ax) };
    let a = mn / mx;
    let s = a * a;
    let mut r = ((-0.0464964749 * s + 0.15931422) * s - 0.327622764) * s * a + a;
    if ay > ax {
        r = 1.57079637 - r;
    }
    if x < 0.0 {
        r = PI - r;
    }
    if y < 0.0 {
        r = -r;
    }
    r
}

#[inline]
pub fn f32_acos(x: f32) -> f32 {
    let clamped = x.clamp(-1.0, 1.0);
    let negate = if clamped < 0.0 { 1.0 } else { 0.0 };
    let v = clamped.abs();
    let mut ret = -0.0187293;
    ret = ret * v + 0.0742610;
    ret = ret * v - 0.2121144;
    ret = ret * v + 1.5707288;
    ret *= f32_sqrt(1.0 - v);
    ret -= 2.0 * negate * ret;
    negate * PI + ret
}

#[derive(Clone, Copy)]
pub struct Rng {
    state: u64,
    inc: u64,
}

impl Rng {
    pub fn new(seed: u64, stream: u64) -> Self {
        let mut r = Self {
            state: 0,
            inc: (stream << 1) | 1,
        };
        r.next_u32();
        r.state = r.state.wrapping_add(seed);
        r.next_u32();
        r
    }

    #[inline]
    pub fn next_u32(&mut self) -> u32 {
        let old = self.state;
        self.state = old
            .wrapping_mul(6364136223846793005u64)
            .wrapping_add(self.inc);
        let xorshifted = (((old >> 18) ^ old) >> 27) as u32;
        let rot = (old >> 59) as u32;
        xorshifted.rotate_right(rot)
    }

    #[inline]
    pub fn next_f32(&mut self) -> f32 {
        (self.next_u32() >> 8) as f32 * (1.0 / 16777216.0)
    }
}

/// Radical inverse (Van der Corput / Halton sequence) for low-discrepancy photon emission.
#[inline]
pub fn halton(mut index: u32, base: u32) -> f32 {
    let mut f = 1.0f32;
    let mut r = 0.0f32;
    let inv_base = 1.0 / (base as f32);
    while index > 0 {
        f *= inv_base;
        r += f * ((index % base) as f32);
        index /= base;
    }
    r
}

/// Build an orthonormal tangent basis (tangent, bitangent) around unit normal `n`.
#[inline]
pub fn make_onb(n: Vec3) -> (Vec3, Vec3) {
    let sign = if n.z >= 0.0 { 1.0 } else { -1.0 };
    let a = -1.0 / (sign + n.z);
    let b = n.x * n.y * a;
    let t = Vec3::new(1.0 + sign * n.x * n.x * a, sign * b, -sign * n.x);
    let bt = Vec3::new(b, sign + n.y * n.y * a, -n.y);
    (t, bt)
}

/// Cosine-weighted hemisphere sample in world space oriented around `normal`.
#[inline]
pub fn sample_cosine_hemisphere(u1: f32, u2: f32, normal: Vec3) -> Vec3 {
    let r = f32_sqrt(u1.clamp(0.0, 0.999999));
    let phi = TWO_PI * u2;
    let (s, c) = f32_sin_cos(phi);
    let x = r * c;
    let y = r * s;
    let z = f32_sqrt((1.0 - u1).max(0.0));
    let (t, b) = make_onb(normal);
    (t * x + b * y + normal * z).normalize()
}

/// Sample a direction uniformly within a cone of half-angle `cos_theta_max` around `axis`.
#[inline]
pub fn sample_cone(u1: f32, u2: f32, axis: Vec3, cos_theta_max: f32) -> (Vec3, f32) {
    let cos_theta = (1.0 - u1) + u1 * cos_theta_max;
    let sin_theta = f32_sqrt((1.0 - cos_theta * cos_theta).max(0.0));
    let phi = TWO_PI * u2;
    let (s, c) = f32_sin_cos(phi);
    let (t, b) = make_onb(axis);
    let dir = (t * (c * sin_theta) + b * (s * sin_theta) + axis * cos_theta).normalize();
    let solid_angle = TWO_PI * (1.0 - cos_theta_max);
    (dir, solid_angle)
}
