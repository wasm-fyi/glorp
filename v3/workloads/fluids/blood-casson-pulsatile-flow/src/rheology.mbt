///|
/// Blood density (kg / m^3) and Casson rheological constants for hematocrit H=0.45.
pub let rho_blood : Double = 1060.0
pub let tau_yield : Double = 0.0042 // Casson yield stress (Pa)
pub let eta_inf : Double = 0.00315  // High-shear Newtonian viscosity (Pa*s)
pub let p_diastolic : Double = 10665.0 // 80 mmHg in Pa
pub let p_venous : Double = 666.0      // 5 mmHg venous sink

///|
/// Typed-function-reference constitutive blood rheology model: (shear_rate, hematocrit) -> tau_w (Pa)
pub fn casson_wall_shear(shear_rate : Double, hematocrit : Double) -> Double {
  let sign = if shear_rate < 0.0 { -1.0 } else { 1.0 }
  let g = if shear_rate < 0.0 { -shear_rate } else { shear_rate }
  // Papanastasiou exponential regularization prevents division by zero at flow reversal
  let reg = 1.0 - @math.exp(-25.0 * g)
  let h_scale = hematocrit / 0.45
  let sqrt_ty = (tau_yield * h_scale * h_scale * h_scale).sqrt()
  let sqrt_eta = (eta_inf * (0.7 + 0.667 * h_scale)).sqrt()
  let sqrt_tau = sqrt_ty * reg + sqrt_eta * g.sqrt()
  sign * sqrt_tau * sqrt_tau
}

///|
/// Alternative Carreau-Yasuda shear-thinning blood model for typed-fn comparison.
pub fn carreau_wall_shear(shear_rate : Double, hematocrit : Double) -> Double {
  let g = if shear_rate < 0.0 { -shear_rate } else { shear_rate }
  let mu0 = 0.056 * (0.6 + 0.89 * hematocrit)
  let mu_inf = eta_inf
  let lambda_t = 3.313
  let mu_app = mu_inf + (mu0 - mu_inf) * @math.pow(1.0 + lambda_t * lambda_t * g * g, -0.3216)
  mu_app * shear_rate
}

///|
/// Physiological ascending aorta systolic/diastolic pulsatile inflow waveform (m^3 / s).
pub fn aortic_inflow_waveform(t : Double, period : Double) -> Double {
  let frac = t / period
  let tau = frac - frac.floor()
  // Systolic ejection pulse over tau in [0, 0.36] with dicrotic notch
  if tau < 0.36 {
    let pi = 3.14159265358979323846
    let s = @math.sin(pi * tau / 0.36)
    let notch = 1.0 - 0.14 * @math.exp(-((tau - 0.31) * (tau - 0.31)) / 0.0008)
    4.6e-4 * s * s * notch + 1.5e-5
  } else {
    // Diastolic slight aortic valve backflow + quiescent decay
    let decay = @math.exp(-(tau - 0.36) * 8.0)
    1.5e-5 - 1.2e-5 * decay * @math.sin(3.14159265 * (tau - 0.36) / 0.15)
  }
}

///|
/// Tube law pressure P(A) = P_d + beta * (sqrt(A) - sqrt(A0))
pub fn tube_pressure(a : Double, a0 : Double, beta : Double) -> Double {
  p_diastolic + beta * (a.sqrt() - a0.sqrt())
}

///|
/// Moens-Korteweg local pulse wave speed c(A) = sqrt(beta / (2 * rho) * sqrt(A))
pub fn wave_speed(a : Double, beta : Double) -> Double {
  ((beta / (2.0 * rho_blood)) * a.sqrt()).sqrt()
}
