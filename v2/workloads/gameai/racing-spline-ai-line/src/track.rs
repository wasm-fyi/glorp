use glam::Vec2;

pub const TRACK_N: usize = 256;

#[derive(Clone, Copy)]
#[allow(dead_code)]
pub struct TrackSample {
    pub pos: Vec2,
    pub tangent: Vec2,
    pub normal: Vec2,
    pub ds: f32,
    pub w_left: f32,
    pub w_right: f32,
    pub grip_mu: f32,
}

#[allow(dead_code)]
pub struct Track {
    pub samples: [TrackSample; TRACK_N],
    pub total_length: f32,
}

#[inline]
fn catmull_rom(p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, t: f32) -> Vec2 {
    let t2 = t * t;
    let t3 = t2 * t;
    0.5 * ((2.0 * p1)
        + (-p0 + p2) * t
        + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
        + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)
}

impl Track {
    /// Builds a closed-loop circuit from control waypoints using Catmull-Rom splines,
    /// then samples `TRACK_N` stations with track widths and surface grip variations.
    pub fn build(variant: u32) -> Self {
        const CP_COUNT: usize = 16;
        let mut cps = [Vec2::ZERO; CP_COUNT];
        for i in 0..CP_COUNT {
            let theta = (i as f32) * core::f32::consts::TAU / (CP_COUNT as f32);
            let (r_base, chicane) = if variant == 0 {
                // Grand Prix circuit: fast sweeping parabola, hairpin, and tight chicane
                let r = 240.0
                    + 75.0 * libm::cosf(2.0 * theta - 0.4)
                    + 42.0 * libm::sinf(3.0 * theta + 0.7)
                    - 28.0 * libm::cosf(5.0 * theta);
                let c = if i == 5 || i == 6 { -26.0 } else if i == 11 { 32.0 } else { 0.0 };
                (r, c)
            } else {
                // Technical circuit: double apex S-bends and tight hairpin
                let r = 210.0
                    + 64.0 * libm::sinf(2.0 * theta + 0.3)
                    + 55.0 * libm::cosf(4.0 * theta - 0.5)
                    + 22.0 * libm::sinf(6.0 * theta);
                let c = if i == 3 { -35.0 } else if i == 9 || i == 10 { 24.0 } else { 0.0 };
                (r, c)
            };
            let rad = r_base + chicane;
            cps[i] = Vec2::new(rad * libm::cosf(theta), rad * 0.72 * libm::sinf(theta));
        }

        let mut raw_pos = [Vec2::ZERO; TRACK_N];
        let mut raw_width_l = [7.5f32; TRACK_N];
        let mut raw_width_r = [7.5f32; TRACK_N];
        let mut raw_mu = [1.35f32; TRACK_N];

        for i in 0..TRACK_N {
            let u = (i as f32) * (CP_COUNT as f32) / (TRACK_N as f32);
            let seg = (u as usize) % CP_COUNT;
            let t = u - (seg as f32);
            let p0 = cps[(seg + CP_COUNT - 1) % CP_COUNT];
            let p1 = cps[seg];
            let p2 = cps[(seg + 1) % CP_COUNT];
            let p3 = cps[(seg + 2) % CP_COUNT];
            raw_pos[i] = catmull_rom(p0, p1, p2, p3, t);

            let phase = (i as f32) * core::f32::consts::TAU / (TRACK_N as f32);
            raw_width_l[i] = 7.2 + 1.8 * libm::sinf(3.0 * phase + variant as f32);
            raw_width_r[i] = 7.2 + 1.6 * libm::cosf(2.0 * phase + 0.5);
            // Slight grip drop in wet/curb sector
            raw_mu[i] = if (i > 95 && i < 120) || (i > 200 && i < 216) {
                1.18
            } else {
                1.42
            };
        }

        let mut samples = [TrackSample {
            pos: Vec2::ZERO,
            tangent: Vec2::X,
            normal: Vec2::Y,
            ds: 1.0,
            w_left: 7.5,
            w_right: 7.5,
            grip_mu: 1.35,
        }; TRACK_N];

        let mut total_length = 0.0f32;
        for i in 0..TRACK_N {
            let prev = raw_pos[(i + TRACK_N - 1) % TRACK_N];
            let cur = raw_pos[i];
            let next = raw_pos[(i + 1) % TRACK_N];
            let ds = (next - cur).length().max(0.25);
            let tang = (next - prev).normalize_or_zero();
            // Leftward normal (-ty, tx)
            let norm = Vec2::new(-tang.y, tang.x);
            samples[i] = TrackSample {
                pos: cur,
                tangent: tang,
                normal: norm,
                ds,
                w_left: raw_width_l[i],
                w_right: raw_width_r[i],
                grip_mu: raw_mu[i],
            };
            total_length += ds;
        }

        Self {
            samples,
            total_length,
        }
    }

    #[inline]
    #[allow(dead_code)]
    pub fn racing_point(&self, i: usize, alpha: f32) -> Vec2 {
        let s = &self.samples[i];
        s.pos + s.normal * alpha
    }
}
