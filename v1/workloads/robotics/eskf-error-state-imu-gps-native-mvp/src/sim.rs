use crate::eskf::ImuSample;
use nalgebra::{UnitQuaternion, Vector3};

struct SplitMix64(u64);

impl SplitMix64 {
    fn next_u64(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E3779B97F4A7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58476D1CE4E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D049BB133111EB);
        z ^ (z >> 31)
    }

    fn next_normal(&mut self) -> f64 {
        let mut s = 0.0;
        for _ in 0..4 {
            let u = ((self.next_u64() >> 11) as f64) / ((1u64 << 53) as f64);
            s += u - 0.5;
        }
        s * 0.8660254037844386
    }
}

pub fn generate_drone_flight(steps: usize, dt: f64, mag_world: Vector3<f64>) -> Vec<ImuSample> {
    let mut rng = SplitMix64(0x7C9E2A418B5D1033);
    let bg_true = Vector3::new(0.014, -0.011, 0.018);
    let ba_true = Vector3::new(-0.07, 0.09, -0.05);
    let g_vec = Vector3::new(0.0, 0.0, 9.80665);

    let mut out = Vec::with_capacity(steps);
    let mut p = Vector3::new(0.0, 0.0, 0.0);
    let mut v = Vector3::new(3.0, 0.0, 0.4);

    for k in 0..steps {
        let t = (k as f64) * dt;
        // High-rate agile drone trajectory: banked circular climb + figure-8 yaw
        let w_orb = 0.85;
        let ax_w = -3.0 * w_orb * libm::sin(w_orb * t);
        let ay_w = 3.0 * w_orb * libm::cos(w_orb * t);
        let az_w = -0.25 * libm::sin(0.6 * t);
        let a_w = Vector3::new(ax_w, ay_w, az_w);

        let roll = 0.32 * libm::sin(w_orb * t);
        let pitch = 0.18 * libm::cos(w_orb * t);
        let yaw = w_orb * t + 0.15 * libm::sin(1.7 * t);
        let q_true = UnitQuaternion::from_euler_angles(roll, pitch, yaw);
        let r_bw = q_true.to_rotation_matrix().into_inner().transpose();

        let gyro_true = Vector3::new(
            0.32 * w_orb * libm::cos(w_orb * t),
            -0.18 * w_orb * libm::sin(w_orb * t),
            w_orb + 0.15 * 1.7 * libm::cos(1.7 * t),
        );
        let accel_true = r_bw * (a_w + g_vec);

        let accel = accel_true
            + ba_true
            + Vector3::new(
                0.035 * rng.next_normal(),
                0.035 * rng.next_normal(),
                0.045 * rng.next_normal(),
            );
        let gyro = gyro_true
            + bg_true
            + Vector3::new(
                0.005 * rng.next_normal(),
                0.005 * rng.next_normal(),
                0.005 * rng.next_normal(),
            );

        p += v * dt + a_w * (0.5 * dt * dt);
        v += a_w * dt;

        let gnss_pos = if k % 20 == 0 {
            Some(
                p + Vector3::new(
                    0.18 * rng.next_normal(),
                    0.18 * rng.next_normal(),
                    0.28 * rng.next_normal(),
                ),
            )
        } else {
            None
        };

        let mag_body = if k % 4 == 0 {
            Some(
                (r_bw * mag_world)
                    + Vector3::new(
                        0.02 * rng.next_normal(),
                        0.02 * rng.next_normal(),
                        0.02 * rng.next_normal(),
                    ),
            )
        } else {
            None
        };

        out.push(ImuSample {
            accel,
            gyro,
            gnss_pos,
            mag_body,
        });
    }

    out
}
