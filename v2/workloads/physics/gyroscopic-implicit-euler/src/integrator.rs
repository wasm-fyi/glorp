use crate::inertia::{skew_symmetric, solve_3x3, GyroBody};
use glam::{Mat3A, Quat, Vec3, Vec3A};

/// Erin Catto / Box2D 1-step Implicit Newton Gyroscopic Integrator in body frame:
///   f(w) = I*(w - w0) + h*(w x (I*w + h_rw) - tau_body) = 0
///   J(w) = I + h * ([w]_x * I - [I*w + h_rw]_x)
///   w_{n+1} = w0 - J(w0)^{-1} * f(w0)
#[inline]
pub fn step_implicit_gyro(body: &mut GyroBody, tau_world: Vec3A, h: f32, newton_steps: usize) {
    let i_diag = body.inertia_diag;
    let i_mat = Mat3A::from_diagonal(i_diag.into());

    // Transform external world torque into body frame
    let tau_body: Vec3A = (body.quat.conjugate() * Vec3::from(tau_world)).into();
    let w0 = body.omega_body;
    let mut w = w0;

    for _ in 0..newton_steps {
        let total_l = i_diag * w + body.rotor_bias_body;
        let f = i_diag * (w - w0) + h * (w.cross(total_l) - tau_body);
        let j = i_mat + h * (skew_symmetric(w) * i_mat - skew_symmetric(total_l));
        let dw = solve_3x3(j, -f);
        w += dw;
    }

    body.omega_body = w;

    // Exponential map orientation update: q_{n+1} = exp(0.5 * h * w_world) * q_n
    let w_world: Vec3 = body.quat * Vec3::from(w);
    let dq = Quat::from_scaled_axis(w_world * h);
    body.quat = (dq * body.quat).normalize();
}

/// Gravity-induced precession torque for a spinning top pivoted at origin:
///   tau_world = (R * r_com) x (0, -m * g, 0)
#[inline]
pub fn gravity_pivot_torque(body: &GyroBody, g: f32) -> Vec3A {
    let r_world: Vec3A = (body.quat * Vec3::from(body.com_offset_body)).into();
    let force_world = Vec3A::new(0.0, -body.mass * g, 0.0);
    r_world.cross(force_world)
}

/// Explicit Euler step (used only in self-check to contrast against implicit stability).
#[inline]
pub fn step_explicit_gyro(body: &mut GyroBody, h: f32) {
    let w = body.omega_body;
    let l = body.inertia_diag * w + body.rotor_bias_body;
    let alpha = -(w.cross(l)) / body.inertia_diag;
    body.omega_body = w + h * alpha;
    let w_world: Vec3 = body.quat * Vec3::from(body.omega_body);
    body.quat = (Quat::from_scaled_axis(w_world * h) * body.quat).normalize();
}
