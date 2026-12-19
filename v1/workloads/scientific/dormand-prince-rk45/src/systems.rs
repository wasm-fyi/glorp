use libm::{fabs, pow, sqrt};
use nalgebra::{SVector, Vector4};

/// Restricted 3-body Arenstorf periodic orbit (Earth-Moon system).
pub fn arenstorf_rhs(_t: f64, y: &Vector4<f64>) -> Vector4<f64> {
    const MU: f64 = 0.012277471;
    const MU_PRIME: f64 = 1.0 - MU;

    let x = y[0];
    let py = y[1];
    let vx = y[2];
    let vy = y[3];

    let dx1 = x + MU;
    let dx2 = x - MU_PRIME;
    let y2 = py * py;
    let r1 = sqrt(dx1 * dx1 + y2);
    let r2 = sqrt(dx2 * dx2 + y2);
    let d1 = r1 * r1 * r1;
    let d2 = r2 * r2 * r2;

    let ax = x + 2.0 * vy - MU_PRIME * dx1 / d1 - MU * dx2 / d2;
    let ay = py - 2.0 * vx - MU_PRIME * py / d1 - MU * py / d2;
    Vector4::new(vx, vy, ax, ay)
}

pub fn arenstorf_jacobi(y: &Vector4<f64>) -> f64 {
    const MU: f64 = 0.012277471;
    const MU_PRIME: f64 = 1.0 - MU;
    let x = y[0];
    let py = y[1];
    let vx = y[2];
    let vy = y[3];
    let r1 = sqrt((x + MU) * (x + MU) + py * py);
    let r2 = sqrt((x - MU_PRIME) * (x - MU_PRIME) + py * py);
    x * x + py * py + 2.0 * (MU_PRIME / r1 + MU / r2) - (vx * vx + vy * vy)
}

/// Eccentric two-body Kepler orbit.
pub fn kepler_rhs(_t: f64, y: &Vector4<f64>) -> Vector4<f64> {
    let r2 = y[0] * y[0] + y[1] * y[1];
    let r3 = r2 * sqrt(r2);
    Vector4::new(y[2], y[3], -y[0] / r3, -y[1] / r3)
}

pub fn kepler_energy(y: &Vector4<f64>) -> f64 {
    let r = sqrt(y[0] * y[0] + y[1] * y[1]);
    0.5 * (y[2] * y[2] + y[3] * y[3]) - 1.0 / r
}

/// 4-species competitive + trophic Lotka-Volterra food-web ODE.
pub fn lotka_volterra_4_rhs(_t: f64, y: &SVector<f64, 4>) -> SVector<f64, 4> {
    let r = [1.0, 0.72, 1.53, 1.27];
    let a = [
        [1.0, 1.09, 1.52, 0.0],
        [0.0, 1.0, 0.44, 1.36],
        [2.33, 0.0, 1.0, 0.47],
        [1.21, 0.51, 0.35, 1.0],
    ];
    let mut dy = SVector::<f64, 4>::zeros();
    for i in 0..4 {
        let mut interact = 0.0;
        for j in 0..4 {
            interact += a[i][j] * y[j];
        }
        dy[i] = r[i] * y[i] * (1.0 - interact);
    }
    dy
}

/// Van der Pol relaxation oscillator (mu = 3.5) with steep slope transitions to exercise PI step rejection.
pub fn van_der_pol_rhs(_t: f64, y: &SVector<f64, 2>) -> SVector<f64, 2> {
    let mu = 3.5;
    let x = y[0];
    let v = y[1];
    SVector::<f64, 2>::new(v, mu * (1.0 - x * x) * v - x)
}

pub fn vec_norm_diff<const N: usize>(a: &SVector<f64, N>, b: &SVector<f64, N>) -> f64 {
    let mut s = 0.0;
    for i in 0..N {
        let d = fabs(a[i] - b[i]);
        s += pow(d, 2.0);
    }
    sqrt(s)
}
