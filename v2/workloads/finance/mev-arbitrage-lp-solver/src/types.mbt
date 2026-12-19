pub(all) enum PoolKind {
  Cpmm
  StableSwap
  ConcentratedV3
}

pub(all) struct Pool {
  id : Int
  dex_id : Int
  kind : PoolKind
  n_coins : Int
  tokens : Array[Int]
  reserves : Array[Double]
  fee_bps : Double
  amp : Double
  // Concentrated V3 virtual liquidity parameters around current sqrt_price
  mut sqrt_p : Double
  tick_band : Double
  liq_active : Double
  liq_outer : Double
}

pub(all) struct SwapEdge {
  from_tok : Int
  to_tok : Int
  pool_idx : Int
  in_coin : Int
  out_coin : Int
  spot_rate : Double
  neg_log_rate : Double
}

pub(all) struct ArbCycle {
  start_tok : Int
  edge_indices : Array[Int]
  spot_gain : Double
}

pub(all) struct BrentResult {
  opt_dx : Double
  gross_out : Double
  net_profit : Double
  iters : Int
}

pub(all) struct BlockSummary {
  spfa_neg_cycles : Int
  candidate_cycles : Int
  executed_arbs : Int
  total_profit : Double
  total_volume : Double
}
