use glam::Vec3;

pub struct ParticleSet {
    pub pos: Vec<Vec3>,
    pub vel: Vec<Vec3>,
    pub rho: Vec<f32>,
    pub press: Vec<f32>,
}

pub fn generate_splashing_fluid() -> ParticleSet {
    let mut pos = Vec::with_capacity(420);
    let mut vel = Vec::with_capacity(420);

    // 1. Dam-break / colliding liquid block inside [0.15, 0.85]^3
    let spacing = 0.048f32;
    for iz in 0..7 {
        for iy in 0..7 {
            for ix in 0..7 {
                let p = Vec3::new(
                    0.18 + (ix as f32) * spacing,
                    0.14 + (iy as f32) * spacing,
                    0.26 + (iz as f32) * spacing,
                );
                // Swirling initial jet to create thin fluid sheets & stretched filaments
                let v = Vec3::new(
                    0.95 * (1.0 - (iy as f32) * 0.08),
                    0.35 * ((ix as f32) - 3.0) * 0.25,
                    -0.40 + 0.30 * ((iz as f32) - 3.0) * 0.2,
                );
                pos.push(p);
                vel.push(v);
            }
        }
    }

    // 2. Impactor droplet cluster plunging downward into the liquid sheet
    for iz in 0..4 {
        for iy in 0..4 {
            for ix in 0..4 {
                let p = Vec3::new(
                    0.56 + (ix as f32) * 0.042,
                    0.52 + (iy as f32) * 0.042,
                    0.44 + (iz as f32) * 0.042,
                );
                let v = Vec3::new(-0.65, -1.35, 0.20);
                pos.push(p);
                vel.push(v);
            }
        }
    }

    let n = pos.len();
    let mut set = ParticleSet {
        pos,
        vel,
        rho: vec![1000.0; n],
        press: vec![0.0; n],
    };

    // Run 10 WCSPH timesteps to deform droplets into realistic anisotropic sheets & splashes
    let h = 0.095f32;
    let h2 = h * h;
    let dt = 0.0055f32;
    let mass = 0.115f32;
    let poly6 = 315.0 / (64.0 * core::f32::consts::PI * h.powi(9));
    let spiky = -45.0 / (core::f32::consts::PI * h.powi(6));

    let mut acc = vec![Vec3::ZERO; n];
    for _step in 0..10 {
        for i in 0..n {
            let mut r = 0.0f32;
            for j in 0..n {
                let d = set.pos[i] - set.pos[j];
                let d2 = d.length_squared();
                if d2 < h2 {
                    let q = h2 - d2;
                    r += mass * poly6 * q * q * q;
                }
            }
            set.rho[i] = r.max(850.0);
            set.press[i] = 18.0 * (set.rho[i] - 1000.0).max(0.0);
        }

        for i in 0..n {
            let mut f = Vec3::new(0.0, -9.81, 0.0);
            for j in 0..n {
                if i == j {
                    continue;
                }
                let d = set.pos[i] - set.pos[j];
                let d2 = d.length_squared();
                if d2 < h2 && d2 > 1e-9 {
                    let dist = d2.sqrt();
                    let dir = d / dist;
                    let hr = h - dist;
                    let fp = -mass
                        * (set.press[i] + set.press[j])
                        / (2.0 * set.rho[j])
                        * spiky
                        * hr
                        * hr;
                    let fv = 0.025 * mass * (set.vel[j] - set.vel[i]) / set.rho[j] * hr;
                    f += dir * fp + fv;
                }
            }
            acc[i] = f;
        }

        for i in 0..n {
            set.vel[i] += acc[i] * dt;
            set.pos[i] += set.vel[i] * dt;
            if set.pos[i].x < 0.08 {
                set.pos[i].x = 0.08;
                set.vel[i].x *= -0.45;
            }
            if set.pos[i].x > 0.92 {
                set.pos[i].x = 0.92;
                set.vel[i].x *= -0.45;
            }
            if set.pos[i].y < 0.08 {
                set.pos[i].y = 0.08;
                set.vel[i].y *= -0.45;
            }
            if set.pos[i].y > 0.92 {
                set.pos[i].y = 0.92;
                set.vel[i].y *= -0.45;
            }
            if set.pos[i].z < 0.08 {
                set.pos[i].z = 0.08;
                set.vel[i].z *= -0.45;
            }
            if set.pos[i].z > 0.92 {
                set.pos[i].z = 0.92;
                set.vel[i].z *= -0.45;
            }
        }
    }

    set
}
