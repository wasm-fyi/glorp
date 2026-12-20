// ============================================================================
// Core Domain Types for Tax-Loss Harvesting & Tracking-Error QP Rebalancer
// ============================================================================

#derive(Eq)
priv enum AccountKind {
  Taxable
  TraditionalIRA
}

priv struct Security {
  id : Int
  sector : Int           // 0 .. 7 (8 GICS sectors)
  equiv_group : Int      // 0 .. 15 (IRS substantially identical group)
  bench_weight : Double
  beta : Double
  sector_load : Double
  idio_vol : Double
  spread_bps : Double
  mut price : Double
}

priv struct TaxLot {
  lot_id : Int
  sec_id : Int
  account : AccountKind
  mut shares : Double
  mut cost_basis_per_share : Double
  acq_day : Int
  is_drip : Bool
  mut wash_adjusted : Bool
}

priv struct PurchaseEvent {
  day : Int
  sec_id : Int
  equiv_group : Int
  account : AccountKind
  shares : Double
  mut wash_consumed : Double
}

priv struct HarvestDecision {
  lot_id : Int
  sec_id : Int
  sold_shares : Double
  realized_pnl : Double
  is_short_term : Bool
  disallowed_loss : Double
  tax_benefit : Double
  tcost : Double
}

priv struct RebalanceConfig {
  st_tax_rate : Double     // e.g. 0.408 (37% federal + 3.8% NIIT)
  lt_tax_rate : Double     // e.g. 0.238 (20% LTCG + 3.8% NIIT)
  min_harvest_alpha : Double
  max_weight : Double
  te_limit_bps : Double
  turnover_penalty : Double
  commission_bps : Double
}

priv struct QuarterMetrics {
  quarter : Int
  harvested_st_loss : Double
  harvested_lt_loss : Double
  disallowed_wash_loss : Double
  realized_tax_alpha : Double
  post_te_bps : Double
  turnover : Double
  blacklisted_groups : Int
}

fn default_config() -> RebalanceConfig {
  {
    st_tax_rate: 0.408,
    lt_tax_rate: 0.238,
    min_harvest_alpha: 18.0,
    max_weight: 0.065,
    te_limit_bps: 115.0,
    turnover_penalty: 0.0018,
    commission_bps: 1.5,
  }
}

fn lcg_next(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val * 6364136223846793005UL + 1442695040888963407UL
  state.val
}

fn rand_uniform(state : Ref[UInt64]) -> Double {
  let r = lcg_next(state) >> 11
  r.to_double() / 9007199254740992.0
}

fn rand_normal_approx(state : Ref[UInt64]) -> Double {
  // Irwin-Hall sum of 6 uniforms -> mean 0, variance 0.5 -> scaled by sqrt(2)
  let mut s = 0.0
  for i = 0; i < 6; i = i + 1 {
    s = s + rand_uniform(state)
  }
  (s - 3.0) * 1.4142135623730951
}
