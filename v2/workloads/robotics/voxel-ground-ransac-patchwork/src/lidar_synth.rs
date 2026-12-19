use glam::Vec3;

#[derive(Clone, Copy)]
pub struct LidarPoint {
    pub pos: Vec3,
    pub gt_ground: bool,
}

#[inline]
fn terrain_height(x: f32, y: f32, scene: u32) -> f32 {
    if scene == 0 {
        // Sloped urban road with mild crown and longitudinal grade
        let crown = -0.0025 * y * y;
        let grade = 0.045 * x + 0.015 * y;
        -1.72 + grade + crown.max(-0.18)
    } else {
        // Undulating off-road hillside
        -1.75
            + 0.03 * x
            + 0.55 * libm::sinf(x * 0.08) * libm::cosf(y * 0.09)
            + 0.25 * libm::sinf((x + y) * 0.05)
    }
}

pub fn synthesize_64beam_scan(scene: u32) -> Vec<LidarPoint> {
    const N_RINGS: usize = 64;
    const N_AZIM: usize = 180;
    let mut pts = Vec::with_capacity(N_RINGS * N_AZIM);

    let sensor_z = 0.0f32;
    let min_el = -24.5f32.to_radians();
    let max_el = 2.0f32.to_radians();

    let mut rng: u64 = 0xD1A5C0DE12345678u64 ^ ((scene as u64) * 0x9E3779B97F4A7C15u64);

    for az_i in 0..N_AZIM {
        let az = (az_i as f32) * (core::f32::consts::TAU / N_AZIM as f32);
        let ca = libm::cosf(az);
        let sa = libm::sinf(az);

        for ring in 0..N_RINGS {
            let t = (ring as f32) / ((N_RINGS - 1) as f32);
            let el = min_el + t * (max_el - min_el);
            let ce = libm::cosf(el);
            let se = libm::sinf(el);

            let dx = ce * ca;
            let dy = ce * sa;
            let dz = se;

            if dz >= -0.01 {
                continue;
            }

            // Ray-march ground intersection
            let mut r = (-1.75 - sensor_z) / dz;
            if r < 2.8 || r > 78.0 {
                continue;
            }
            for _ in 0..3 {
                let gx = r * dx;
                let gy = r * dy;
                let gz = terrain_height(gx, gy, scene);
                r = (gz - sensor_z) / dz;
            }
            if r < 2.8 || r > 78.0 {
                continue;
            }

            let mut px = r * dx;
            let mut py = r * dy;
            let mut pz = r * dz;
            let mut is_ground = true;

            if scene == 0 {
                // Raised curbs along y = +/- 6.5m
                if libm::fabsf(py) > 6.5 && libm::fabsf(py) < 8.5 {
                    pz += 0.24;
                    is_ground = false;
                }
                // Car obstacle #1: x in [14, 19], y in [-2.8, -0.6]
                if px > 14.0 && px < 19.0 && py > -2.8 && py < -0.6 {
                    let t_hit = 14.0 / dx.max(0.1);
                    if t_hit < r {
                        px = t_hit * dx;
                        py = t_hit * dy;
                        pz = terrain_height(px, py, scene) + 0.8 + 0.5 * libm::sinf(ring as f32);
                        is_ground = false;
                    }
                }
                // Car obstacle #2: x in [-22, -16], y in [1.2, 3.6]
                if px > -22.0 && px < -16.0 && py > 1.2 && py < 3.6 {
                    let t_hit = (-16.0 / dx.min(-0.1)).abs();
                    if t_hit < r {
                        px = t_hit * dx;
                        py = t_hit * dy;
                        pz = terrain_height(px, py, scene) + 0.9 + 0.4 * libm::cosf(ring as f32);
                        is_ground = false;
                    }
                }
                // Roadside poles / pedestrians
                let d_p1 = (px - 9.0) * (px - 9.0) + (py - 5.2) * (py - 5.2);
                let d_p2 = (px + 11.0) * (px + 11.0) + (py + 4.8) * (py + 4.8);
                if d_p1 < 0.7 || d_p2 < 0.7 {
                    pz += 1.15;
                    is_ground = false;
                }
            } else {
                // Off-road boulders & tree trunks
                let d_b1 = (px - 16.0) * (px - 16.0) + (py - 8.0) * (py - 8.0);
                let d_b2 = (px + 18.0) * (px + 18.0) + (py + 12.0) * (py + 12.0);
                let d_b3 = (px - 7.0) * (px - 7.0) + (py + 19.0) * (py + 19.0);
                if d_b1 < 3.2 || d_b2 < 4.0 || d_b3 < 2.6 {
                    pz += 0.85;
                    is_ground = false;
                }
            }

            // Deterministic sensor range jitter (~1.5 cm)
            rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            let jitter = (((rng >> 40) & 0xFF) as f32 * (1.0 / 255.0) - 0.5) * 0.03;
            pts.push(LidarPoint {
                pos: Vec3::new(px, py, pz + jitter),
                gt_ground: is_ground,
            });
        }
    }

    pts
}
