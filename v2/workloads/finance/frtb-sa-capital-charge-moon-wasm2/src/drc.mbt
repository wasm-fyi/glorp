///|
/// Basel III MAR22 Default Risk Charge (DRC) Engine.
/// Computes Gross Jump-to-Default (JTD), maturity-weighted obligor-level netting
/// respecting seniority hierarchy (MAR22.20), Hedge Benefit Ratio (HBR), and
/// rating-weighted DRC across Non-Securitisation, Securitisation Non-CTP, and CTP.

///|
pub(all) struct DrcResult {
  non_sec_corp : Double
  non_sec_sov : Double
  non_sec_muni : Double
  sec_non_ctp : Double
  sec_ctp : Double
  total_drc : Double
}

///|
priv struct ObligorBook {
  rating_idx : Int
  drc_bucket : DrcBucket
  // Net JTD per seniority tier (0=Equity, 1=Sub, 2=Senior, 3=Covered)
  long_by_sen : FixedArray[Double]
  short_by_sen : FixedArray[Double]
}

///|
fn maturity_weight(maturity : Double, is_cash_equity : Bool) -> Double {
  if is_cash_equity {
    // MAR22.14: cash equities assigned 1-year (or 3-month) horizon; standard 1.0
    1.0
  } else if maturity >= 1.0 {
    1.0
  } else if maturity <= 0.25 {
    0.25
  } else {
    maturity
  }
}

///|
/// Gross JTD per MAR22.11:
///   Long credit exposure:  max(LGD * notional + P&L, 0)
///   Short credit exposure: min(LGD * notional + P&L, 0)  (notional < 0)
fn gross_jtd(pos : JtdPosition) -> (Double, Double) {
  let lgd = pos.seniority.lgd()
  let mw = maturity_weight(pos.maturity, pos.is_cash_equity)
  if pos.notional >= 0.0 {
    let raw = lgd * pos.notional + pos.pnl
    let j = if raw > 0.0 { raw * mw } else { 0.0 }
    (j, 0.0)
  } else {
    let raw = lgd * pos.notional + pos.pnl
    let j = if raw < 0.0 { (-raw) * mw } else { 0.0 }
    (0.0, j)
  }
}

///|
/// Seniority-aware obligor netting (MAR22.20):
/// A short exposure in a MORE senior claim (higher rank) can offset a long exposure
/// in the same or LESS senior claim (e.g. short senior offsets long sub/equity),
/// while a short equity/sub exposure cannot offset a long senior/covered claim.
fn net_obligor_jtd(ob : ObligorBook) -> (Double, Double) {
  let rem_long = FixedArray::make(4, 0.0)
  let rem_short = FixedArray::make(4, 0.0)
  for r = 0; r < 4; r = r + 1 {
    rem_long[r] = ob.long_by_sen[r]
    rem_short[r] = ob.short_by_sen[r]
  }

  // First net within the same seniority tier
  for r = 0; r < 4; r = r + 1 {
    let m = if rem_long[r] < rem_short[r] { rem_long[r] } else { rem_short[r] }
    rem_long[r] = rem_long[r] - m
    rem_short[r] = rem_short[r] - m
  }

  // Then allow remaining senior short (rank s) to offset junior long (rank l < s)
  for s = 3; s >= 1; s = s - 1 {
    let mut avail = rem_short[s]
    if avail <= 0.0 {
      continue
    }
    for l = s - 1; l >= 0; l = l - 1 {
      if avail <= 0.0 {
        break
      }
      let m = if rem_long[l] < avail { rem_long[l] } else { avail }
      rem_long[l] = rem_long[l] - m
      avail = avail - m
    }
    rem_short[s] = avail
  }

  let mut net_l = 0.0
  let mut net_s = 0.0
  for r = 0; r < 4; r = r + 1 {
    net_l = net_l + rem_long[r]
    net_s = net_s + rem_short[r]
  }
  (net_l, net_s)
}

///|
fn bucket_drc_charge(
  sum_long_jtd : Double,
  sum_short_jtd : Double,
  sum_rw_long : Double,
  sum_rw_short : Double,
) -> Double {
  let denom = sum_long_jtd + sum_short_jtd
  let hbr = if denom > 1.0e-12 { sum_long_jtd / denom } else { 0.0 }
  let raw = sum_rw_long - hbr * sum_rw_short
  if raw > 0.0 { raw } else { 0.0 }
}

///|
/// Compute complete Basel III MAR22 Default Risk Charge across all three sub-charges.
pub fn compute_drc(positions : Array[JtdPosition]) -> DrcResult {
  // 1. Non-Securitisation DRC: group by obligor using HashMap
  let obligors : @hashmap.HashMap[Int, ObligorBook] = @hashmap.HashMap::new(capacity=64)
  let obligor_keys : Array[Int] = []

  // Securitisation accumulators (12 tranche buckets)
  let sec_nonctp_long = FixedArray::make(12, 0.0)
  let sec_nonctp_short = FixedArray::make(12, 0.0)
  let sec_nonctp_rw_l = FixedArray::make(12, 0.0)
  let sec_nonctp_rw_s = FixedArray::make(12, 0.0)

  let mut ctp_long = 0.0
  let mut ctp_short = 0.0
  let mut ctp_rw_l = 0.0
  let mut ctp_rw_s = 0.0

  for i = 0; i < positions.length(); i = i + 1 {
    let p = positions[i]
    let (jl, js) = gross_jtd(p)
    let rw = drc_rating_rw(p.rating_idx)

    if p.is_sec_non_ctp {
      let tb = p.tranche_bucket % 12
      // Securitisation Non-CTP tranche risk weight (floor 15% for non-senior / HY)
      let tranche_rw = if rw < 0.02 { rw * 1.5 } else { rw * 1.8 }
      let capped_rw = if tranche_rw > 1.0 { 1.0 } else { tranche_rw }
      sec_nonctp_long[tb] = sec_nonctp_long[tb] + jl
      sec_nonctp_short[tb] = sec_nonctp_short[tb] + js
      sec_nonctp_rw_l[tb] = sec_nonctp_rw_l[tb] + capped_rw * jl
      sec_nonctp_rw_s[tb] = sec_nonctp_rw_s[tb] + capped_rw * js
    } else if p.is_sec_ctp {
      let ctp_rw = if rw * 1.25 > 1.0 { 1.0 } else { rw * 1.25 }
      ctp_long = ctp_long + jl
      ctp_short = ctp_short + js
      ctp_rw_l = ctp_rw_l + ctp_rw * jl
      ctp_rw_s = ctp_rw_s + ctp_rw * js
    } else {
      let rank = p.seniority.rank()
      match obligors.get(p.obligor_id) {
        Some(ob) => {
          ob.long_by_sen[rank] = ob.long_by_sen[rank] + jl
          ob.short_by_sen[rank] = ob.short_by_sen[rank] + js
        }
        None => {
          let l_arr = FixedArray::make(4, 0.0)
          let s_arr = FixedArray::make(4, 0.0)
          l_arr[rank] = jl
          s_arr[rank] = js
          obligors.set(p.obligor_id, {
            rating_idx: p.rating_idx,
            drc_bucket: p.drc_bucket,
            long_by_sen: l_arr,
            short_by_sen: s_arr,
          })
          obligor_keys.push(p.obligor_id)
        }
      }
    }
  }

  // Sort obligor IDs for strict deterministic accumulation order
  for i = 1; i < obligor_keys.length(); i = i + 1 {
    let key = obligor_keys[i]
    let mut j = i - 1
    while j >= 0 && obligor_keys[j] > key {
      obligor_keys[j + 1] = obligor_keys[j]
      j = j - 1
    }
    obligor_keys[j + 1] = key
  }

  // Aggregate per Non-Securitisation DRC bucket (0=Corp, 1=Sov, 2=Muni)
  let sum_l = FixedArray::make(3, 0.0)
  let sum_s = FixedArray::make(3, 0.0)
  let sum_rw_l = FixedArray::make(3, 0.0)
  let sum_rw_s = FixedArray::make(3, 0.0)

  for i = 0; i < obligor_keys.length(); i = i + 1 {
    match obligors.get(obligor_keys[i]) {
      Some(ob) => {
        let (nl, ns) = net_obligor_jtd(ob)
        let rw = drc_rating_rw(ob.rating_idx)
        let b = match ob.drc_bucket {
          Corporates => 0
          Sovereigns => 1
          LocalGovMuni => 2
        }
        sum_l[b] = sum_l[b] + nl
        sum_s[b] = sum_s[b] + ns
        sum_rw_l[b] = sum_rw_l[b] + rw * nl
        sum_rw_s[b] = sum_rw_s[b] + rw * ns
      }
      None => ()
    }
  }

  let corp = bucket_drc_charge(sum_l[0], sum_s[0], sum_rw_l[0], sum_rw_s[0])
  let sov = bucket_drc_charge(sum_l[1], sum_s[1], sum_rw_l[1], sum_rw_s[1])
  let muni = bucket_drc_charge(sum_l[2], sum_s[2], sum_rw_l[2], sum_rw_s[2])

  let mut sec_non_ctp = 0.0
  for tb = 0; tb < 12; tb = tb + 1 {
    sec_non_ctp = sec_non_ctp + bucket_drc_charge(
      sec_nonctp_long[tb],
      sec_nonctp_short[tb],
      sec_nonctp_rw_l[tb],
      sec_nonctp_rw_s[tb],
    )
  }

  let sec_ctp = bucket_drc_charge(ctp_long, ctp_short, ctp_rw_l, ctp_rw_s)
  let total_drc = corp + sov + muni + sec_non_ctp + sec_ctp

  {
    non_sec_corp: corp,
    non_sec_sov: sov,
    non_sec_muni: muni,
    sec_non_ctp,
    sec_ctp,
    total_drc,
  }
}
