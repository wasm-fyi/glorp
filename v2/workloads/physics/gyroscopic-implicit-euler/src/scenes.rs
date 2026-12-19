use crate::inertia::GyroBody;
use crate::integrator::{gravity_pivot_torque, step_implicit_gyro};
use glam::{Quat, Vec3, Vec3A};

struct Lcg(u32);

impl Lcg {
    fn next_f32(&mut self) -> f32 {
        self.0 = self.0.wrapping_mul(1664525).wrapping_add(1013904223);
        (self.0 >> 8) as f32 / 16777216.0
    }
}

pub fn run_dzhanibekov_ensemble(out_bodies: &mut Vec<GyroBody>) -> (f32, f32) {
    let mut rng = Lcg(0xCAFEBABE);
    let mut bodies = Vec::with_capacity(24);
    let mut init_energies = [0.0f32; 24];
    let mut init_ang_mom = [0.0f32; 24];

    for i in 0..24 {
        let ratio = 20.0 + (i as f32) * 18.0;
        let inertia = Vec3A::new(ratio, ratio * 0.28 + 1.5, 1.0);
        // Spin near the unstable intermediate axis (Y) with small perturbation
        let spin = 12.0 + rng.next_f32() * 22.0;
        let perturb = 0.08 + rng.next_f32() * 0.25;
        let body = GyroBody {
            quat: Quat::from_euler(
                glam::EulerRot::XYZ,
                rng.next_f32() * 1.5,
                rng.next_f32() * 1.5,
                rng.next_f32() * 1.5,
            )
            .normalize(),
            omega_body: Vec3A::new(perturb, spin, -0.5 * perturb),
            inertia_diag: inertia,
            rotor_bias_body: Vec3A::ZERO,
            com_offset_body: Vec3A::ZERO,
            mass: 2.5,
        };
        init_energies[i] = body.kinetic_energy();
        init_ang_mom[i] = body.angular_momentum_world().length();
        bodies.push(body);
    }

    let h = 1.0 / 480.0;
    for _step in 0..720 {
        for b in bodies.iter_mut() {
            step_implicit_gyro(b, Vec3A::ZERO, h, 1);
        }
    }

    let mut max_e_ratio = 0.0f32;
    let mut max_l_drift = 0.0f32;
    for i in 0..24 {
        let e_ratio = bodies[i].kinetic_energy() / init_energies[i];
        let l_drift = (bodies[i].angular_momentum_world().length() - init_ang_mom[i]).abs() / init_ang_mom[i];
        if e_ratio > max_e_ratio {
            max_e_ratio = e_ratio;
        }
        if l_drift > max_l_drift {
            max_l_drift = l_drift;
        }
        out_bodies.push(bodies[i]);
    }
    (max_e_ratio, max_l_drift)
}

pub fn run_precessing_tops(out_bodies: &mut Vec<GyroBody>) -> f32 {
    let mut rng = Lcg(0x8BADF00D);
    let mut bodies = Vec::with_capacity(24);

    for i in 0..24 {
        let tilt = 0.25 + rng.next_f32() * 0.55;
        let spin = 180.0 + (i as f32) * 11.0;
        let body = GyroBody {
            quat: Quat::from_axis_angle(Vec3::X, tilt).normalize(),
            omega_body: Vec3A::new((rng.next_f32() - 0.5) * 1.5, spin, (rng.next_f32() - 0.5) * 1.5),
            inertia_diag: Vec3A::new(14.0 + (i as f32) * 0.8, 0.35, 14.0 + (i as f32) * 0.8),
            rotor_bias_body: Vec3A::ZERO,
            com_offset_body: Vec3A::new(0.0, 0.42, 0.0),
            mass: 3.2,
        };
        bodies.push(body);
    }

    let h = 1.0 / 180.0;
    for _step in 0..720 {
        for b in bodies.iter_mut() {
            let tau = gravity_pivot_torque(b, 9.81);
            step_implicit_gyro(b, tau, h, 1);
        }
    }

    let mut max_omega = 0.0f32;
    for b in bodies {
        let wlen = b.omega_body.length();
        if wlen > max_omega {
            max_omega = wlen;
        }
        out_bodies.push(b);
    }
    max_omega
}

pub fn run_reaction_wheel_satellites(out_bodies: &mut Vec<GyroBody>) {
    let mut rng = Lcg(0xDEAD10CC);
    let mut bodies = Vec::with_capacity(16);

    for i in 0..16 {
        let body = GyroBody {
            quat: Quat::from_axis_angle(
                Vec3::new(0.4, 0.8, 0.45).normalize(),
                0.2 * (i as f32),
            ),
            omega_body: Vec3A::new(
                4.0 + rng.next_f32() * 8.0,
                -3.0 + rng.next_f32() * 6.0,
                12.0 + rng.next_f32() * 14.0,
            ),
            inertia_diag: Vec3A::new(420.0, 12.0, 380.0),
            rotor_bias_body: Vec3A::new(0.0, 0.0, 1500.0 + (i as f32) * 120.0),
            com_offset_body: Vec3A::ZERO,
            mass: 85.0,
        };
        bodies.push(body);
    }

    let h = 1.0 / 60.0;
    for step in 0..600 {
        let pulse = ((step as f32) * 0.05).sin() * 6.0;
        for (idx, b) in bodies.iter_mut().enumerate() {
            let tau = Vec3A::new(pulse, -0.5 * pulse, ((idx as f32) - 8.0) * 0.35);
            step_implicit_gyro(b, tau, h, 1);
        }
    }

    for b in bodies {
        out_bodies.push(b);
    }
}
