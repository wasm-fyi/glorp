fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  let s = v * scale
  let q = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  q.reinterpret_as_uint64()
}

fn run_wave_scenario(
  g : AcousticGrid3D,
  variant : Int,
  n_steps : Int,
  f0 : Double,
  dipole : Bool,
  h_in : UInt64
) -> (UInt64, Bool) {
  reset_wavefields(g)
  init_heterogeneous_medium(g, variant)

  // Stable Courant number for 3D 4th-order staggered stencil: dt <= 0.495 * dh / (sqrt(3) * c_max * (|c1|+|c2|))
  let dh = 10.0
  let inv_dh = 1.0 / dh
  let c_max = 3400.0
  let dt = 0.00072
  let t0 = 1.2 / f0

  let ax = build_cpml_axis(NX, PML_W, dh, dt, c_max)
  let ay = build_cpml_axis(NY, PML_W, dh, dt, c_max)
  let az = build_cpml_axis(NZ, PML_W, dh, dt, c_max)
  let rec = new_receivers()

  let mut h = h_in
  let mut max_total_energy = 0.0
  let mut final_total_energy = 0.0

  for step = 0; step < n_steps; step = step + 1 {
    step_velocity_4th(g, ax, ay, az, inv_dh, dt)
    step_pressure_4th(g, ax, ay, az, inv_dh, dt)

    // Inject acoustic source(s) into pressure field
    let t = (step.to_double() + 0.5) * dt
    let src_amp = ricker_wavelet(t, f0, t0) * 1.0e5
    let s1 = idx3(11, 12, 8)
    g.p[s1] = g.p[s1] + src_amp
    if dipole {
      let s2 = idx3(13, 12, 8)
      g.p[s2] = g.p[s2] - 0.85 * src_amp
    }

    record_receivers(g, rec)

    if (step % 8) == 7 || step == n_steps - 1 {
      let (pe, ke) = compute_total_energy(g)
      let tot = pe + ke
      if tot > max_total_energy {
        max_total_energy = tot
      }
      final_total_energy = tot
      h = fnv1a_u64(h, quant_f64(pe, 1.0e6))
      h = fnv1a_u64(h, quant_f64(ke, 1.0e6))
    }
  }

  // Sanity check: waves propagated to receivers and total energy stayed finite and bounded
  if max_total_energy <= 0.0 || final_total_energy > 1.0e12 {
    return (h, false)
  }
  for m = 0; m < rec.coords.length(); m = m + 1 {
    h = fnv1a_u64(h, quant_f64(rec.peak_abs[m], 1.0e6))
    h = fnv1a_u64(h, quant_f64(rec.energy_sum[m], 1.0e5))
  }

  // Hash interior wavefield cross-section slice k = 12
  for j = PML_W; j < NY - PML_W; j = j + 2 {
    for i = PML_W; i < NX - PML_W; i = i + 2 {
      let idx = idx3(i, j, 12)
      h = fnv1a_u64(h, quant_f64(g.p[idx], 1.0e6))
      h = fnv1a_u64(h, quant_f64(g.vz[idx], 1.0e8))
    }
  }

  (h, true)
}

pub fn benchmark() -> UInt64 {
  let g = new_acoustic_grid()
  let mut h = 14695981039346656037UL

  let (h1, ok1) = run_wave_scenario(g, 0, 44, 42.0, false, h)
  if !ok1 {
    return 0xDEAD0001UL
  }
  let (h2, ok2) = run_wave_scenario(g, 1, 36, 55.0, true, h1)
  if !ok2 {
    return 0xDEAD0002UL
  }
  h = h2
  h
}
