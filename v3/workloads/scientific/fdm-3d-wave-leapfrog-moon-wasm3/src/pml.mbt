// Convolutional Perfectly Matched Layer (CPML) 1D grading profiles for integer & staggered half-grid points
struct CpmlAxis {
  a_int : FixedArray[Double]
  b_int : FixedArray[Double]
  inv_k_int : FixedArray[Double]
  a_half : FixedArray[Double]
  b_half : FixedArray[Double]
  inv_k_half : FixedArray[Double]
}

fn build_cpml_axis(n : Int, pml_w : Int, dh : Double, dt : Double, c_max : Double) -> CpmlAxis {
  let a_int = FixedArray::make(n, 0.0)
  let b_int = FixedArray::make(n, 1.0)
  let inv_k_int = FixedArray::make(n, 1.0)
  let a_half = FixedArray::make(n, 0.0)
  let b_half = FixedArray::make(n, 1.0)
  let inv_k_half = FixedArray::make(n, 1.0)

  let thickness = pml_w.to_double() * dh
  // Optimal theoretical reflection parameter sigma_max for 4th-order FDTD
  let r_coeff = 1.0e-5
  let sigma_max = -(3.0 + 1.0) * c_max * (-11.512925464970229) / (2.0 * thickness)
  let _ = r_coeff
  // Use standard CPML scaling: sigma_max = 0.8 * (m + 1) / (dh * sqrt(eps/mu)) ~ 1.8 * c_max / thickness
  let sig_opt = 3.2 * c_max / thickness
  let kappa_max = 3.0
  let alpha_max = 0.08 * c_max / dh

  for i = 0; i < n; i = i + 1 {
    // Integer grid coordinate i
    let mut dist_int = 0.0
    if i < pml_w {
      dist_int = (pml_w - i).to_double() * dh
    } else if i >= n - pml_w {
      dist_int = (i - (n - 1 - pml_w)).to_double() * dh
    }
    if dist_int > 0.0 {
      let norm = dist_int / thickness
      let norm3 = pow_pos(norm, 3)
      let sig = sig_opt * norm3
      let kap = 1.0 + (kappa_max - 1.0) * norm3
      let alp = alpha_max * (1.0 - norm)
      let b = fast_exp(-(sig / kap + alp) * dt)
      let denom = sig * kap + kap * kap * alp
      let a = if denom > 1.0e-18 { (sig / denom) * (b - 1.0) } else { 0.0 }
      b_int[i] = b
      a_int[i] = a
      inv_k_int[i] = 1.0 / kap
    }

    // Half-grid staggered coordinate i + 0.5
    let pos = i.to_double() + 0.5
    let mut dist_half = 0.0
    let left_edge = pml_w.to_double()
    let right_edge = (n - 1 - pml_w).to_double()
    if pos < left_edge {
      dist_half = (left_edge - pos) * dh
    } else if pos > right_edge {
      dist_half = (pos - right_edge) * dh
    }
    if dist_half > 0.0 {
      let mut norm = dist_half / thickness
      if norm > 1.0 {
        norm = 1.0
      }
      let norm3 = pow_pos(norm, 3)
      let sig = sig_opt * norm3
      let kap = 1.0 + (kappa_max - 1.0) * norm3
      let alp = alpha_max * (1.0 - norm)
      let b = fast_exp(-(sig / kap + alp) * dt)
      let denom = sig * kap + kap * kap * alp
      let a = if denom > 1.0e-18 { (sig / denom) * (b - 1.0) } else { 0.0 }
      b_half[i] = b
      a_half[i] = a
      inv_k_half[i] = 1.0 / kap
    }
  }
  let _ = sigma_max
  { a_int, b_int, inv_k_int, a_half, b_half, inv_k_half }
}
