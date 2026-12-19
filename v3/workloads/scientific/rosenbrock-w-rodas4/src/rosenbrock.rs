use nalgebra::{Const, DimMin, LU, SMatrix, SVector, ToTypenum};

use crate::combustion::StiffOdeSystem;

// Kaps-Rentrop / Hairer-Wanner 4-stage order-4(3) Rosenbrock transformed coefficients
const GAMMA: f64 = 0.395;

const ALPHA21: f64 = 1.1088607594936708;
const ALPHA31: f64 = 2.3770852619819607;
const ALPHA32: f64 = 0.1850114988898734;

const C21: f64 = -4.920188402397051;
const C31: f64 = 1.055588686049351;
const C32: f64 = 3.351817267668642;
const C41: f64 = 3.846869007047317;
const C42: f64 = 3.4271092412701307;
const C43: f64 = -2.162408848755007;

const M1: f64 = 1.8456832404082613;
const M2: f64 = 0.13697968943635327;
const M3: f64 = 0.7129097783295112;
const M4: f64 = 0.6329113924050632;

const E1: f64 = -0.0483187017676836;
const E2: f64 = 0.6471108651065931;
const E3: f64 = -0.21868766605023549;
const E4: f64 = 0.6329113924050632;

pub struct Rodas4Stats {
    pub final_state: [f64; 8],
    pub accepted_steps: u32,
    pub rejected_steps: u32,
    pub lu_factorizations: u32,
    pub min_dt: f64,
    pub max_dt: f64,
}

/// Integrates a stiff N-dimensional ODE from `t0` to `t_end` using a 4-stage
/// linearly-implicit Rosenbrock-W (RODAS4) method with reused LU factorization.
pub fn integrate_rosenbrock_w<const N: usize, S: StiffOdeSystem<N>>(
    sys: &S,
    y0: SVector<f64, N>,
    t0: f64,
    t_end: f64,
    dt_init: f64,
    rtol: f64,
    atol: f64,
    max_steps: u32,
) -> Rodas4Stats
where
    Const<N>: ToTypenum + DimMin<Const<N>, Output = Const<N>>,
{
    let mut t = t0;
    let mut dt = dt_init;
    let mut y = y0;

    let mut accepted_steps: u32 = 0;
    let mut rejected_steps: u32 = 0;
    let mut lu_factorizations: u32 = 0;
    let mut min_dt = dt_init;
    let mut max_dt = dt_init;

    let eye = SMatrix::<f64, N, N>::identity();
    let mut cached_lu: Option<LU<f64, nalgebra::Const<N>, nalgebra::Const<N>>> = None;
    let mut cached_jac = sys.jacobian(&y);
    let mut cached_dt = -1.0;
    let mut steps_since_jac: u32 = 0;

    for _ in 0..max_steps {
        if t >= t_end {
            break;
        }
        if t + dt > t_end {
            dt = t_end - t;
        }

        // Reuse Jacobian and LU factor when acting in Rosenbrock-W mode and step size is close
        let need_jac = cached_lu.is_none() || steps_since_jac >= 4;
        if need_jac {
            cached_jac = sys.jacobian(&y);
            steps_since_jac = 0;
        }
        let need_lu = need_jac || libm::fabs(dt - cached_dt) > 0.08 * cached_dt;
        if need_lu {
            let w_mat = eye * (1.0 / (GAMMA * dt)) - cached_jac;
            cached_lu = Some(w_mat.lu());
            cached_dt = dt;
            lu_factorizations += 1;
        }

        let lu = cached_lu.as_ref().unwrap();
        let f0 = sys.rhs(&y);

        // Stage 1
        let mut u1 = f0;
        if !lu.solve_mut(&mut u1) {
            u1 = SVector::<f64, N>::zeros();
        }

        // Stage 2
        let y2 = y + u1 * ALPHA21;
        let mut u2 = sys.rhs(&y2) + u1 * (C21 / dt);
        if !lu.solve_mut(&mut u2) {
            u2 = SVector::<f64, N>::zeros();
        }

        // Stage 3
        let y3 = y + u1 * ALPHA31 + u2 * ALPHA32;
        let f3 = sys.rhs(&y3);
        let mut u3 = f3 + u1 * (C31 / dt) + u2 * (C32 / dt);
        if !lu.solve_mut(&mut u3) {
            u3 = SVector::<f64, N>::zeros();
        }

        // Stage 4 reuses f3 (ALPHA41 == ALPHA31, ALPHA42 == ALPHA32, ALPHA43 == 0)
        let mut u4 = f3 + u1 * (C41 / dt) + u2 * (C42 / dt) + u3 * (C43 / dt);
        if !lu.solve_mut(&mut u4) {
            u4 = SVector::<f64, N>::zeros();
        }

        let y_next = y + u1 * M1 + u2 * M2 + u3 * M3 + u4 * M4;
        let err_vec = u1 * E1 + u2 * E2 + u3 * E3 + u4 * E4;

        let mut err_sq = 0.0;
        for i in 0..N {
            let sc = atol + rtol * libm::fmax(libm::fabs(y[i]), libm::fabs(y_next[i]));
            let r = err_vec[i] / sc;
            err_sq += r * r;
        }
        let err_norm = libm::sqrt(err_sq / (N as f64));

        if err_norm <= 1.0 {
            t += dt;
            y = y_next;
            accepted_steps += 1;
            steps_since_jac += 1;
            if dt < min_dt {
                min_dt = dt;
            }
            if dt > max_dt {
                max_dt = dt;
            }

            let fac = if err_norm < 1.0e-12 {
                4.0
            } else {
                0.9 * libm::pow(err_norm, -0.25)
            };
            dt *= fac.clamp(0.5, 3.0);
            if dt > 0.25 * (t_end - t0) {
                dt = 0.25 * (t_end - t0);
            }
        } else {
            rejected_steps += 1;
            // Force fresh Jacobian & LU on rejection
            cached_lu = None;
            let fac = (0.9 * libm::pow(err_norm, -0.25)).clamp(0.1, 0.5);
            dt *= fac;
            if dt < 1.0e-14 {
                break;
            }
        }
    }

    let mut final_state = [0.0; 8];
    for i in 0..N {
        final_state[i] = y[i];
    }

    Rodas4Stats {
        final_state,
        accepted_steps,
        rejected_steps,
        lu_factorizations,
        min_dt,
        max_dt,
    }
}
