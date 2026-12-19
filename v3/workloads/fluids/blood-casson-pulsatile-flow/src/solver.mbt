///|
fn clamp_area(a : Double, a0 : Double) -> Double {
  let lo = a0 * 0.35
  let hi = a0 * 2.5
  if a < lo { lo } else if a > hi { hi } else { a }
}

///|
/// Compute physical flux F(A, Q) and non-Newtonian Casson friction source term S(A, Q).
fn eval_flux_and_source(
  a_in : Double,
  q : Double,
  a0 : Double,
  beta : Double,
  rheology_fn : (Double, Double) -> Double,
  hematocrit : Double,
) -> (Double, Double, Double) {
  let a = clamp_area(a_in, a0)
  let pi = 3.14159265358979323846
  let r = (a / pi).sqrt()
  let u = q / a
  // Momentum flux: Q^2 / A + (beta / (3 * rho)) * A^(3/2)
  let mom_flux = (q * q) / a + (beta / (3.0 * rho_blood)) * a * a.sqrt()
  // Wall shear rate for parabolic-blunted Casson profile: gamma_dot = 4 * u / R
  let gamma_dot = (4.0 * u) / r
  let tau_w = rheology_fn(gamma_dot, hematocrit)
  let friction = -(2.0 * pi * r * tau_w) / rho_blood
  (mom_flux, friction, tau_w)
}

///|
/// 2-step MacCormack / Lax-Wendroff predictor-corrector step on a single arterial segment.
fn step_vessel_maccormack(
  v : VesselNode,
  dt : Double,
  rheology_fn : (Double, Double) -> Double,
  hematocrit : Double,
) -> Unit {
  let n = v.n_cells
  let inv_dx = 1.0 / v.dx
  let a0 = v.a0
  let beta = v.beta

  // Precompute fluxes at current time level
  let f_q = FixedArray::make(n, 0.0)
  let s_q = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let (fq, sq, tw) = eval_flux_and_source(v.area[i], v.flow[i], a0, beta, rheology_fn, hematocrit)
    f_q[i] = fq
    s_q[i] = sq
    v.wss[i] = tw
    let abs_tw = if tw < 0.0 { -tw } else { tw }
    v.wss_abs_sum[i] = v.wss_abs_sum[i] + abs_tw * dt
    v.wss_signed_sum[i] = v.wss_signed_sum[i] + tw * dt
  }

  // Predictor (forward spatial differences)
  for i = 0; i < n - 1; i = i + 1 {
    let ap = v.area[i] - dt * inv_dx * (v.flow[i + 1] - v.flow[i])
    let qp = v.flow[i] - dt * inv_dx * (f_q[i + 1] - f_q[i]) + dt * s_q[i]
    v.area_pred[i] = clamp_area(ap, a0)
    v.flow_pred[i] = qp
  }
  v.area_pred[n - 1] = v.area[n - 1]
  v.flow_pred[n - 1] = v.flow[n - 1]

  // Corrector (backward spatial differences) on interior cells [1 .. n-2]
  let fp_q = FixedArray::make(n, 0.0)
  let sp_q = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let (fq, sq, _) = eval_flux_and_source(v.area_pred[i], v.flow_pred[i], a0, beta, rheology_fn, hematocrit)
    fp_q[i] = fq
    sp_q[i] = sq
  }
  for i = 1; i < n - 1; i = i + 1 {
    let ac = 0.5 * (v.area[i] + v.area_pred[i] - dt * inv_dx * (v.flow_pred[i] - v.flow_pred[i - 1]))
    let qc = 0.5 * (v.flow[i] + v.flow_pred[i] - dt * inv_dx * (fp_q[i] - fp_q[i - 1]) + dt * sp_q[i])
    v.area[i] = clamp_area(ac, a0)
    v.flow[i] = qc
  }
  // Smooth boundary-adjacent extrapolation prior to Riemann coupling
  v.area[0] = clamp_area(0.85 * v.area[0] + 0.15 * v.area[1], a0)
  v.area[n - 1] = clamp_area(0.85 * v.area[n - 1] + 0.15 * v.area[n - 2], a0)
}

///|
/// Solve 3-vessel bifurcation junction via Riemann characteristic invariants & Newton iteration.
fn couple_bifurcation(p : VesselNode, d1 : VesselNode, d2 : VesselNode) -> Unit {
  let np = p.n_cells - 1
  let ap_in = p.area[np]
  let qp_in = p.flow[np]
  let cp_in = wave_speed(ap_in, p.beta)
  let up_in = qp_in / ap_in
  // Forward invariant leaving parent: W1 = u + 4*c
  let w1_p = up_in + 4.0 * cp_in

  let a1_in = d1.area[0]
  let q1_in = d1.flow[0]
  let c1_in = wave_speed(a1_in, d1.beta)
  let w2_1 = (q1_in / a1_in) - 4.0 * c1_in

  let a2_in = d2.area[0]
  let q2_in = d2.flow[0]
  let c2_in = wave_speed(a2_in, d2.beta)
  let w2_2 = (q2_in / a2_in) - 4.0 * c2_in

  // Solve for parent star pressure P_star matching Q_p(P_star) = Q_1(P_star) + Q_2(P_star)
  let mut a_p = ap_in
  let mut a_1 = a1_in
  let mut a_2 = a2_in
  for iter = 0; iter < 6; iter = iter + 1 {
    ignore(iter)
    let p_p = tube_pressure(a_p, p.a0, p.beta)
    // Match daughter areas to parent static pressure P_p
    let sq_a1 = d1.a0.sqrt() + (p_p - p_diastolic) / d1.beta
    let sq_a2 = d2.a0.sqrt() + (p_p - p_diastolic) / d2.beta
    a_1 = clamp_area(if sq_a1 > 0.0 { sq_a1 * sq_a1 } else { d1.a0 * 0.5 }, d1.a0)
    a_2 = clamp_area(if sq_a2 > 0.0 { sq_a2 * sq_a2 } else { d2.a0 * 0.5 }, d2.a0)

    let cp = wave_speed(a_p, p.beta)
    let c1 = wave_speed(a_1, d1.beta)
    let c2 = wave_speed(a_2, d2.beta)

    let q_p = a_p * (w1_p - 4.0 * cp)
    let q_1 = a_1 * (w2_1 + 4.0 * c1)
    let q_2 = a_2 * (w2_2 + 4.0 * c2)
    let res = q_p - q_1 - q_2
    // Derivative d(res)/d(a_p) ~ -(4*cp + up_in)/... ~ -10.0 * cp
    let sens = (4.0 * cp) + (4.0 * c1 * (a_1 * p.beta) / (a_p * d1.beta)) + (4.0 * c2 * (a_2 * p.beta) / (a_p * d2.beta))
    let da = res / (if sens > 1.0e-6 { sens } else { 1.0 })
    a_p = clamp_area(a_p + 0.5 * da, p.a0)
  }

  let cp_f = wave_speed(a_p, p.beta)
  let c1_f = wave_speed(a_1, d1.beta)
  let c2_f = wave_speed(a_2, d2.beta)
  p.area[np] = a_p
  p.flow[np] = a_p * (w1_p - 4.0 * cp_f)
  d1.area[0] = a_1
  d1.flow[0] = a_1 * (w2_1 + 4.0 * c1_f)
  d2.area[0] = a_2
  d2.flow[0] = a_2 * (w2_2 + 4.0 * c2_f)
}

///|
/// Couple terminal vessel outlet to 3-element Windkessel (R1, C, R2) ODE.
fn couple_windkessel(v : VesselNode, wk : WindkesselTerm, dt : Double) -> Unit {
  let n = v.n_cells - 1
  let a_in = v.area[n]
  let q_in = v.flow[n]
  let c_in = wave_speed(a_in, v.beta)
  let w1 = (q_in / a_in) + 4.0 * c_in

  // Solve P(A) = P_cap + R1 * Q(A) via damped Newton
  let mut a = a_in
  for it = 0; it < 5; it = it + 1 {
    ignore(it)
    let c = wave_speed(a, v.beta)
    let q = a * (w1 - 4.0 * c)
    let p_a = tube_pressure(a, v.a0, v.beta)
    let p_wk = wk.p_cap + wk.r1 * q
    let f = p_a - p_wk
    let df = (v.beta / (2.0 * a.sqrt())) + wk.r1 * 5.0 * c
    a = clamp_area(a - 0.65 * (f / df), v.a0)
  }
  let c_f = wave_speed(a, v.beta)
  let q_f = a * (w1 - 4.0 * c_f)
  v.area[n] = a
  v.flow[n] = q_f

  // Backward-Euler Windkessel capacitor update: C * dPc/dt = Q - (Pc - Pven)/R2
  let inv_tau = 1.0 / (wk.r2 * wk.c_comp)
  let num = wk.p_cap + dt * ((q_f / wk.c_comp) + p_venous * inv_tau)
  wk.p_cap = num / (1.0 + dt * inv_tau)
  wk.q_last = q_f
}

///|
/// Recursively advance the entire GC arterial tree by one time step.
pub fn step_tree(
  node : VesselNode,
  dt : Double,
  rheology_fn : (Double, Double) -> Double,
  hematocrit : Double,
) -> Unit {
  step_vessel_maccormack(node, dt, rheology_fn, hematocrit)
  match node.boundary {
    Bifurcation(d1, d2) => {
      couple_bifurcation(node, d1, d2)
      step_tree(d1, dt, rheology_fn, hematocrit)
      step_tree(d2, dt, rheology_fn, hematocrit)
    }
    Windkessel(wk) => couple_windkessel(node, wk, dt)
  }
}

///|
/// Apply ascending aorta systolic/diastolic flow boundary condition via Riemann W2 invariant.
pub fn apply_aortic_inflow(root : VesselNode, q_inflow : Double) -> Unit {
  let a0 = root.area[0]
  let q0 = root.flow[0]
  let c0 = wave_speed(a0, root.beta)
  let w2 = (q0 / a0) - 4.0 * c0
  let mut a = a0
  for it = 0; it < 4; it = it + 1 {
    ignore(it)
    let c = wave_speed(a, root.beta)
    let q_cur = a * (w2 + 4.0 * c)
    let da = (q_inflow - q_cur) / (5.0 * c)
    a = clamp_area(a + 0.6 * da, root.a0)
  }
  root.area[0] = a
  root.flow[0] = q_inflow
}
