// Progressive Refinement Radiosity Solver (Cohen, Chen, Wallace & Greenberg 1988).
// Iteratively shoots highest-energy unshot patch radiosity onto a 5-face hemicube,
// applies reciprocity transfer, tracks energy convergence, adds ambient correction,
// and computes Gouraud-smoothed vertex radiosities.

priv struct SolverStats {
  shots_taken : Int
  initial_unshot : Double
  final_unshot : Double
  avg_ff_coverage : Double
  total_radiosity_power : Double
}

fn solve_progressive_radiosity(
  mesh : RadiosityMesh,
  max_shots : Int
) -> SolverStats {
  let patches = mesh.patches
  let n = patches.length()
  let hc = Hemicube::new(n)

  let mut shots_taken = 0
  let mut ff_cov_acc = 0.0

  for step = 0; step < max_shots; step = step + 1 {
    // Select shooting patch with maximum unshot radiant power: Area_i * sum(unshot_i)
    let mut best_idx = -1
    let mut best_power = 0.0
    for i = 0; i < n; i = i + 1 {
      let p = patches[i]
      let pwr = p.area * p.unshot.sum()
      if pwr > best_power {
        best_power = pwr
        best_idx = i
      }
    }

    if best_idx < 0 || best_power < 1.0e-3 * mesh.initial_emitted_power / n.to_double() {
      break
    }

    let ff_sum = hc.compute_form_factors(mesh, best_idx)
    ff_cov_acc = ff_cov_acc + ff_sum

    let shooter = patches[best_idx]
    let shot_rad = shooter.unshot
    let shot_area = shooter.area

    // Distribute unshot radiosity to all visible receiver patches via reciprocity:
    // F_{j -> s} = F_{s -> j} * (Area_s / Area_j)
    for j = 0; j < n; j = j + 1 {
      let f_sj = hc.ff[j]
      if f_sj > 0.0 {
        let recv = patches[j]
        let f_js = clamp_d(f_sj * (shot_area / recv.area), 0.0, 1.0)
        let delta = recv.reflectance.mul(shot_rad).scale(f_js)
        recv.rad = recv.rad.add(delta)
        recv.unshot = recv.unshot.add(delta)
      }
    }

    shooter.unshot = Rgb::zero()
    shots_taken = shots_taken + 1
  }

  // Compute remaining unshot radiosity and apply Cohen (1988) ambient convergence term
  let mut rem_r = 0.0
  let mut rem_g = 0.0
  let mut rem_b = 0.0
  let mut final_unshot = 0.0
  for i = 0; i < n; i = i + 1 {
    let p = patches[i]
    rem_r = rem_r + p.area * p.unshot.r
    rem_g = rem_g + p.area * p.unshot.g
    rem_b = rem_b + p.area * p.unshot.b
    final_unshot = final_unshot + p.area * p.unshot.sum()
  }

  let inv_a = 1.0 / mesh.total_area
  let r_avg = mesh.avg_reflectance
  let amb_r = (rem_r * inv_a) / (1.0 - clamp_d(r_avg.r, 0.0, 0.95))
  let amb_g = (rem_g * inv_a) / (1.0 - clamp_d(r_avg.g, 0.0, 0.95))
  let amb_b = (rem_b * inv_a) / (1.0 - clamp_d(r_avg.b, 0.0, 0.95))
  let ambient = Rgb::new(amb_r, amb_g, amb_b)

  let mut total_rad_power = 0.0
  for i = 0; i < n; i = i + 1 {
    let p = patches[i]
    p.rad = p.rad.add(p.reflectance.mul(ambient))
    total_rad_power = total_rad_power + p.area * p.rad.sum()
  }

  let avg_ff_coverage = if shots_taken > 0 {
    ff_cov_acc / shots_taken.to_double()
  } else {
    0.0
  }

  {
    shots_taken,
    initial_unshot: mesh.initial_emitted_power,
    final_unshot,
    avg_ff_coverage,
    total_radiosity_power: total_rad_power,
  }
}

/// Evaluate Gouraud-smoothed radiosity at arbitrary world-space probe `(pos, normal)`
/// by area-weighted inverse-distance interpolation over co-oriented nearby patches.
fn sample_smoothed_radiosity(mesh : RadiosityMesh, pos : Vec3, normal : Vec3) -> Rgb {
  let patches = mesh.patches
  let mut wr = 0.0
  let mut wg = 0.0
  let mut wb = 0.0
  let mut wsum = 0.0
  for i = 0; i < patches.length(); i = i + 1 {
    let p = patches[i]
    if p.normal.dot(normal) > 0.85 {
      let d2 = p.center.sub(pos).len_sq()
      if d2 < 1.2 {
        let w = p.area / (d2 + 0.04)
        wr = wr + w * p.rad.r
        wg = wg + w * p.rad.g
        wb = wb + w * p.rad.b
        wsum = wsum + w
      }
    }
  }
  if wsum > 1.0e-9 {
    let inv = 1.0 / wsum
    Rgb::new(wr * inv, wg * inv, wb * inv)
  } else {
    Rgb::zero()
  }
}
