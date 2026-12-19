///|
/// Basel III MAR21 Sensitivity-Based Method (SbM) & MAR23 Residual Risk Add-On (RRAO).
/// Implements Delta, Vega, and Curvature risk aggregation across all 7 risk classes
/// and all 3 correlation scenarios (Low, Medium, High) with exact MAR21 cross-bucket
/// fallback handling.

///|
pub(all) struct ScenarioCharge {
  low : Double
  medium : Double
  high : Double
}

///|
pub fn ScenarioCharge::worst(self : ScenarioCharge) -> Double {
  let m1 = if self.low > self.medium { self.low } else { self.medium }
  if m1 > self.high { m1 } else { self.high }
}

///|
pub(all) struct RiskClassCapital {
  risk_class : RiskClass
  delta : ScenarioCharge
  vega : ScenarioCharge
  curvature : ScenarioCharge
  total_capital : Double
}

///|
/// Aggregate weighted sensitivities inside a single bucket for a given scenario.
/// Returns multivalue tuple `(K_b, S_b)` where `K_b` is bucket capital and `S_b` is sum of WS.
fn aggregate_linear_bucket(
  items : Array[Sensitivity],
  ws_vals : Array[Double],
  corr_fn : (Sensitivity, Sensitivity) -> Double,
  scen : CorrScenario,
  is_other_bucket : Bool,
) -> (Double, Double) {
  let n = items.length()
  if n == 0 {
    return (0.0, 0.0)
  }
  if is_other_bucket {
    // Basel III "Other sector" buckets (e.g. Equity bucket 11 / CSR bucket 16):
    // simple sum of absolute weighted sensitivities, no diversification
    let mut sum_abs = 0.0
    let mut sum_signed = 0.0
    for i = 0; i < n; i = i + 1 {
      let w = ws_vals[i]
      sum_abs = sum_abs + w.abs()
      sum_signed = sum_signed + w
    }
    return (sum_abs, sum_signed)
  }

  let mut sum_sq = 0.0
  let mut sum_signed = 0.0
  for i = 0; i < n; i = i + 1 {
    let wi = ws_vals[i]
    sum_signed = sum_signed + wi
    sum_sq = sum_sq + wi * wi
    let si = items[i]
    for j = i + 1; j < n; j = j + 1 {
      let wj = ws_vals[j]
      let base_rho = corr_fn(si, items[j])
      let rho = scenario_scale_corr(base_rho, scen)
      sum_sq = sum_sq + 2.0 * rho * wi * wj
    }
  }
  let kb = if sum_sq > 0.0 { sum_sq.sqrt() } else { 0.0 }
  (kb, sum_signed)
}

///|
/// Cross-bucket linear aggregation (MAR21.4) with regulatory fallback for negative radicand.
fn aggregate_linear_across_buckets(
  bucket_ids : Array[Int],
  k_vals : Array[Double],
  s_vals : Array[Double],
  inter_corr : (Int, Int) -> Double,
  scen : CorrScenario,
  other_bucket_id : Int,
) -> Double {
  let nb = bucket_ids.length()
  let mut other_add = 0.0
  let mut diag = 0.0
  let mut cross = 0.0

  for i = 0; i < nb; i = i + 1 {
    let bi = bucket_ids[i]
    let ki = k_vals[i]
    if bi == other_bucket_id {
      other_add = other_add + ki
      continue
    }
    diag = diag + ki * ki
    let si = s_vals[i]
    for j = i + 1; j < nb; j = j + 1 {
      let bj = bucket_ids[j]
      if bj == other_bucket_id {
        continue
      }
      let g = scenario_scale_corr(inter_corr(bi, bj), scen)
      cross = cross + 2.0 * g * si * s_vals[j]
    }
  }

  let total_sq = diag + cross
  if total_sq >= 0.0 {
    total_sq.sqrt() + other_add
  } else {
    // MAR21.4 fallback: clamp S_b to [-K_b, +K_b]
    let mut fallback_cross = 0.0
    for i = 0; i < nb; i = i + 1 {
      let bi = bucket_ids[i]
      if bi == other_bucket_id {
        continue
      }
      let ki = k_vals[i]
      let si_raw = s_vals[i]
      let si = if si_raw > ki { ki } else if si_raw < -ki { -ki } else { si_raw }
      for j = i + 1; j < nb; j = j + 1 {
        let bj = bucket_ids[j]
        if bj == other_bucket_id {
          continue
        }
        let kj = k_vals[j]
        let sj_raw = s_vals[j]
        let sj = if sj_raw > kj { kj } else if sj_raw < -kj { -kj } else { sj_raw }
        let g = scenario_scale_corr(inter_corr(bi, bj), scen)
        fallback_cross = fallback_cross + 2.0 * g * si * sj
      }
    }
    let fb_sq = diag + fallback_cross
    (if fb_sq > 0.0 { fb_sq.sqrt() } else { 0.0 }) + other_add
  }
}

///|
/// Curvature bucket aggregation (MAR21.5) for one shock direction (up or down).
/// Returns `(K_b, S_b)` using asymmetric `psi(CVR_k, CVR_l)` and squared correlations `rho^2`.
fn aggregate_curvature_bucket(
  items : Array[Sensitivity],
  cvr_vals : Array[Double],
  corr_fn : (Sensitivity, Sensitivity) -> Double,
  scen : CorrScenario,
  is_other_bucket : Bool,
) -> (Double, Double) {
  let n = items.length()
  if n == 0 {
    return (0.0, 0.0)
  }
  if is_other_bucket {
    let mut sum_pos = 0.0
    for i = 0; i < n; i = i + 1 {
      if cvr_vals[i] > 0.0 {
        sum_pos = sum_pos + cvr_vals[i]
      }
    }
    return (sum_pos, sum_pos)
  }

  let mut sum_sq = 0.0
  let mut sum_cvr = 0.0
  for i = 0; i < n; i = i + 1 {
    let ci = cvr_vals[i]
    sum_cvr = sum_cvr + ci
    let pos_i = if ci > 0.0 { ci } else { 0.0 }
    sum_sq = sum_sq + pos_i * pos_i
    let si = items[i]
    for j = i + 1; j < n; j = j + 1 {
      let cj = cvr_vals[j]
      // psi(ci, cj) = 0 if both ci < 0 and cj < 0, else 1
      if ci < 0.0 && cj < 0.0 {
        continue
      }
      let base_rho = corr_fn(si, items[j])
      let rho = scenario_scale_corr(base_rho, scen)
      let rho2 = rho * rho
      sum_sq = sum_sq + 2.0 * rho2 * ci * cj
    }
  }
  let kb = if sum_sq > 0.0 { sum_sq.sqrt() } else { 0.0 }
  (kb, sum_cvr)
}

///|
/// Cross-bucket curvature aggregation (MAR21.5(4)) choosing worst of up/down per bucket.
fn aggregate_curvature_scenario(
  bucket_ids : Array[Int],
  buckets : Array[Array[Sensitivity]],
  kernel : RiskClassKernel,
  scen : CorrScenario,
  other_bucket_id : Int,
) -> Double {
  let nb = bucket_ids.length()
  let k_sel : Array[Double] = []
  let s_sel : Array[Double] = []

  for b_idx = 0; b_idx < nb; b_idx = b_idx + 1 {
    let bid = bucket_ids[b_idx]
    let items = buckets[b_idx]
    let n = items.length()
    let cvr_up : Array[Double] = []
    let cvr_dn : Array[Double] = []
    for i = 0; i < n; i = i + 1 {
      let s = items[i]
      let rw = (kernel.delta_rw)(s.bucket, s.tenor_idx, s.sub_type)
      // MAR21.5(2): CVR_k^+ = -(V(x+RW) - V(x) - RW * s_k)
      //             CVR_k^- = -(V(x-RW) - V(x) + RW * s_k)
      cvr_up.push(-(s.cvr_up_pnl - rw * s.delta))
      cvr_dn.push(-(s.cvr_dn_pnl + rw * s.delta))
    }
    let is_other = bid == other_bucket_id
    let (ku, su) = aggregate_curvature_bucket(
      items,
      cvr_up,
      kernel.intra_corr,
      scen,
      is_other,
    )
    let (kd, sd) = aggregate_curvature_bucket(
      items,
      cvr_dn,
      kernel.intra_corr,
      scen,
      is_other,
    )
    if ku >= kd {
      k_sel.push(ku)
      s_sel.push(su)
    } else {
      k_sel.push(kd)
      s_sel.push(sd)
    }
  }

  let mut other_add = 0.0
  let mut diag = 0.0
  let mut cross = 0.0
  for i = 0; i < nb; i = i + 1 {
    let bi = bucket_ids[i]
    let ki = k_sel[i]
    if bi == other_bucket_id {
      other_add = other_add + ki
      continue
    }
    diag = diag + ki * ki
    let si = s_sel[i]
    for j = i + 1; j < nb; j = j + 1 {
      let bj = bucket_ids[j]
      if bj == other_bucket_id {
        continue
      }
      let sj = s_sel[j]
      if si < 0.0 && sj < 0.0 {
        continue
      }
      let g = scenario_scale_corr((kernel.inter_corr)(bi, bj), scen)
      let g2 = g * g
      cross = cross + 2.0 * g2 * si * sj
    }
  }
  let sq = diag + cross
  (if sq > 0.0 { sq.sqrt() } else { 0.0 }) + other_add
}

///|
fn other_bucket_for_class(rc : RiskClass) -> Int {
  match rc {
    CSRNonSec => 15
    Equity => 10
    Commodity => 10
    _ => -1
  }
}

///|
/// Compute full Delta, Vega, and Curvature capital across Low/Medium/High scenarios
/// for one FRTB risk class using `moonbitlang/core/hashmap` bucket partitioning.
pub fn compute_risk_class_sbm(
  sensitivities : Array[Sensitivity],
  rc : RiskClass,
) -> RiskClassCapital {
  let kernel = make_risk_kernel(rc)
  let other_bid = other_bucket_for_class(rc)

  // Group sensitivities by bucket using HashMap
  let bucket_map : @hashmap.HashMap[Int, Array[Sensitivity]] = @hashmap.HashMap::new(capacity=24)
  let bucket_ids : Array[Int] = []
  for i = 0; i < sensitivities.length(); i = i + 1 {
    let s = sensitivities[i]
    if s.risk_class != rc {
      continue
    }
    match bucket_map.get(s.bucket) {
      Some(arr) => arr.push(s)
      None => {
        let arr : Array[Sensitivity] = [s]
        bucket_map.set(s.bucket, arr)
        bucket_ids.push(s.bucket)
      }
    }
  }

  // Deterministic bucket order via insertion sort
  for i = 1; i < bucket_ids.length(); i = i + 1 {
    let key = bucket_ids[i]
    let mut j = i - 1
    while j >= 0 && bucket_ids[j] > key {
      bucket_ids[j + 1] = bucket_ids[j]
      j = j - 1
    }
    bucket_ids[j + 1] = key
  }

  let buckets : Array[Array[Sensitivity]] = []
  let delta_ws_buckets : Array[Array[Double]] = []
  let vega_ws_buckets : Array[Array[Double]] = []

  for b = 0; b < bucket_ids.length(); b = b + 1 {
    let bid = bucket_ids[b]
    let items = match bucket_map.get(bid) {
      Some(a) => a
      None => []
    }
    buckets.push(items)
    let dws : Array[Double] = []
    let vws : Array[Double] = []
    let vrw = (kernel.vega_rw)(bid)
    for k = 0; k < items.length(); k = k + 1 {
      let s = items[k]
      let drw = (kernel.delta_rw)(s.bucket, s.tenor_idx, s.sub_type)
      dws.push(drw * s.delta)
      vws.push(vrw * s.vega)
    }
    delta_ws_buckets.push(dws)
    vega_ws_buckets.push(vws)
  }

  // Helper returning (low, med, high) for linear Delta/Vega
  let eval_linear = fn(
    ws_all : Array[Array[Double]],
    corr_fn : (Sensitivity, Sensitivity) -> Double,
  ) -> ScenarioCharge {
    let run_scen = fn(sc : CorrScenario) -> Double {
      let k_arr : Array[Double] = []
      let s_arr : Array[Double] = []
      for b = 0; b < bucket_ids.length(); b = b + 1 {
        let bid = bucket_ids[b]
        let (kb, sb) = aggregate_linear_bucket(
          buckets[b],
          ws_all[b],
          corr_fn,
          sc,
          bid == other_bid,
        )
        k_arr.push(kb)
        s_arr.push(sb)
      }
      aggregate_linear_across_buckets(
        bucket_ids,
        k_arr,
        s_arr,
        kernel.inter_corr,
        sc,
        other_bid,
      )
    }
    { low: run_scen(Low), medium: run_scen(Medium), high: run_scen(High) }
  }

  let delta_ch = eval_linear(delta_ws_buckets, kernel.intra_corr)
  let vega_ch = eval_linear(vega_ws_buckets, kernel.vega_intra_corr)
  let cvr_ch : ScenarioCharge = {
    low: aggregate_curvature_scenario(bucket_ids, buckets, kernel, Low, other_bid),
    medium: aggregate_curvature_scenario(bucket_ids, buckets, kernel, Medium, other_bid),
    high: aggregate_curvature_scenario(bucket_ids, buckets, kernel, High, other_bid),
  }

  // MAR21.6: Overall scenario selection across risk classes or worst-case per risk class
  let total_capital = delta_ch.worst() + vega_ch.worst() + cvr_ch.worst()
  {
    risk_class: rc,
    delta: delta_ch,
    vega: vega_ch,
    curvature: cvr_ch,
    total_capital,
  }
}

///|
/// Basel III MAR23 Residual Risk Add-On (RRAO): 1.0% exotic + 0.1% other residual risk.
pub fn compute_rrao(positions : Array[RraoPosition]) -> Double {
  let mut total = 0.0
  for i = 0; i < positions.length(); i = i + 1 {
    let p = positions[i]
    let rw = if p.is_exotic { 0.01 } else { 0.001 }
    total = total + p.notional.abs() * rw
  }
  total
}
