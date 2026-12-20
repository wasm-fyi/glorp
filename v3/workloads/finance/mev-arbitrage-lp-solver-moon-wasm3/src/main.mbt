fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn splitmix64(rng : Ref[UInt64]) -> UInt64 {
  rng.val = rng.val + 0x9E3779B97F4A7C15UL
  let mut z = rng.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  let mut s = v * scale
  if s > 9.0e17 { s = 9.0e17 }
  if s < -9.0e17 { s = -9.0e17 }
  let q = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  q.reinterpret_as_uint64()
}

fn make_cpmm(id : Int, dex : Int, t0 : Int, t1 : Int, r0 : Double, r1 : Double, fee_bps : Double) -> Pool {
  {
    id,
    dex_id: dex,
    kind: Cpmm,
    n_coins: 2,
    tokens: [t0, t1],
    reserves: [r0, r1],
    fee_bps,
    amp: 0.0,
    sqrt_p: 1.0,
    tick_band: 1.0,
    liq_active: 0.0,
    liq_outer: 0.0,
  }
}

fn make_stableswap3(id : Int, dex : Int, t0 : Int, t1 : Int, t2 : Int, r0 : Double, r1 : Double, r2 : Double, amp : Double, fee_bps : Double) -> Pool {
  {
    id,
    dex_id: dex,
    kind: StableSwap,
    n_coins: 3,
    tokens: [t0, t1, t2],
    reserves: [r0, r1, r2],
    fee_bps,
    amp,
    sqrt_p: 1.0,
    tick_band: 1.0,
    liq_active: 0.0,
    liq_outer: 0.0,
  }
}

fn make_v3(id : Int, dex : Int, t0 : Int, t1 : Int, r0 : Double, r1 : Double, fee_bps : Double) -> Pool {
  let sp = @math.exp(0.5 * @math.ln(r1 / r0))
  let liq_act = @math.exp(0.5 * @math.ln(r0 * r1)) * 1.4
  {
    id,
    dex_id: dex,
    kind: ConcentratedV3,
    n_coins: 2,
    tokens: [t0, t1],
    reserves: [r0, r1],
    fee_bps,
    amp: 0.0,
    sqrt_p: sp,
    tick_band: 1.12,
    liq_active: liq_act,
    liq_outer: liq_act * 0.35,
  }
}

fn verify_kat() -> Bool {
  // 1. Two CPMM pools with clear 20% price dislocation:
  // Pool 0: 100 ETH / 200,000 USDC (price = 2000 USDC/ETH)
  // Pool 1: 100 ETH / 240,000 USDC (price = 2400 USDC/ETH)
  let pools : Array[Pool] = [
    make_cpmm(0, 0, 0, 1, 100.0, 200000.0, 30.0),
    make_cpmm(1, 1, 0, 1, 100.0, 240000.0, 30.0),
  ]
  let edges = build_edges(pools)
  let cycles = enumerate_profitable_cycles(2, pools.length(), edges, [1], 2)
  if cycles.length() == 0 {
    return false
  }
  let best = cycles[0]
  // Optimal input for USDC -> ETH(Pool0) -> USDC(Pool1) is ~9000 USDC with ~846 USDC profit
  let opt = brent_maximize_profit(pools, edges, best, 10.0, 80000.0, 5.0)
  if opt.net_profit <= 800.0 || opt.opt_dx <= 5000.0 || opt.opt_dx >= 15000.0 {
    return false
  }

  // Verify derivative vanishes near opt.opt_dx
  let eps = 0.05
  let p_lo = eval_cycle_output(pools, edges, best, opt.opt_dx - eps) - (opt.opt_dx - eps) - 5.0
  let p_hi = eval_cycle_output(pools, edges, best, opt.opt_dx + eps) - (opt.opt_dx + eps) - 5.0
  if p_lo > opt.net_profit + 1.0e-4 || p_hi > opt.net_profit + 1.0e-4 {
    return false
  }

  // 2. StableSwap depeg vs CPMM pool
  let ss_pools : Array[Pool] = [
    make_stableswap3(0, 2, 0, 1, 2, 650000.0, 1450000.0, 1000000.0, 20.0, 4.0),
    make_cpmm(1, 0, 0, 1, 500000.0, 500000.0, 5.0),
  ]
  let ss_edges = build_edges(ss_pools)
  let ss_cycles = enumerate_profitable_cycles(3, ss_pools.length(), ss_edges, [0, 1], 2)
  if ss_cycles.length() == 0 {
    return false
  }
  let ss_opt = brent_maximize_profit(ss_pools, ss_edges, ss_cycles[0], 100.0, 200000.0, 2.0)
  if ss_opt.net_profit <= 100.0 {
    return false
  }

  // 3. Equilibrium pools (identical ratios + 30 bps fee) -> zero profitable cycles
  let eq_pools : Array[Pool] = [
    make_cpmm(0, 0, 0, 1, 100.0, 200000.0, 30.0),
    make_cpmm(1, 1, 0, 1, 250.0, 500000.0, 30.0),
  ]
  let eq_edges = build_edges(eq_pools)
  let eq_cycles = enumerate_profitable_cycles(2, eq_pools.length(), eq_edges, [0, 1], 2)
  if eq_cycles.length() != 0 {
    return false
  }

  true
}

fn build_defi_universe() -> Array[Pool] {
  // 14 tokens:
  // 0:USDC, 1:WETH, 2:USDT, 3:DAI, 4:WBTC, 5:wstETH, 6:rETH, 7:ARB, 8:LINK, 9:UNI, 10:AAVE, 11:CRV, 12:LDO, 13:MKR
  // Reference USD prices: USDC=1, WETH=2800, USDT=1, DAI=1, WBTC=68000, wstETH=3250, rETH=3100,
  // ARB=1.1, LINK=18, UNI=11, AAVE=160, CRV=0.65, LDO=2.2, MKR=2100
  let pools : Array[Pool] = [
    // Stablecoin 3-pool (Curve) & pairwise CPMM/V3
    make_stableswap3(0, 2, 0, 2, 3, 4500000.0, 4500000.0, 4500000.0, 100.0, 4.0),
    make_cpmm(1, 0, 0, 2, 1200000.0, 1200000.0, 5.0),
    make_cpmm(2, 1, 2, 3, 950000.0, 950000.0, 5.0),

    // Major WETH / Stablecoin pools across UniV2, Sushi, UniV3
    make_v3(3, 3, 1, 0, 2800.0, 7840000.0, 5.0),
    make_cpmm(4, 0, 1, 0, 1400.0, 3920000.0, 30.0),
    make_cpmm(5, 1, 1, 2, 1100.0, 3080000.0, 30.0),
    make_v3(6, 3, 1, 3, 900.0, 2520000.0, 30.0),

    // WBTC / WETH & WBTC / Stables
    make_v3(7, 3, 4, 1, 120.0, 2914.2857, 5.0),
    make_cpmm(8, 0, 4, 0, 80.0, 5440000.0, 30.0),
    make_cpmm(9, 1, 4, 2, 55.0, 3740000.0, 30.0),
    make_cpmm(10, 0, 4, 1, 65.0, 1578.57, 30.0),

    // LST triangular routes (WETH, wstETH, rETH, USDC)
    make_stableswap3(11, 2, 1, 5, 6, 3500.0, 3015.38, 3161.29, 45.0, 4.0),
    make_v3(12, 3, 5, 1, 1800.0, 2089.2857, 5.0),
    make_cpmm(13, 0, 6, 1, 950.0, 1051.7857, 30.0),
    make_cpmm(14, 1, 5, 0, 700.0, 2275000.0, 30.0),

    // Altcoin pools (ARB, LINK, UNI, AAVE, CRV, LDO, MKR)
    make_v3(15, 3, 7, 0, 1800000.0, 1980000.0, 5.0),
    make_cpmm(16, 0, 7, 1, 1200000.0, 471.428, 30.0),
    make_cpmm(17, 1, 7, 2, 850000.0, 935000.0, 30.0),

    make_v3(18, 3, 8, 1, 140000.0, 900.0, 30.0),
    make_cpmm(19, 0, 8, 0, 110000.0, 1980000.0, 30.0),
    make_cpmm(20, 1, 8, 4, 75000.0, 19.8529, 30.0),

    make_v3(21, 3, 9, 1, 210000.0, 825.0, 30.0),
    make_cpmm(22, 0, 9, 0, 160000.0, 1760000.0, 30.0),

    make_v3(23, 3, 10, 1, 16000.0, 914.2857, 30.0),
    make_cpmm(24, 0, 10, 0, 12000.0, 1920000.0, 30.0),
    make_cpmm(25, 1, 10, 3, 8000.0, 1280000.0, 30.0),

    make_cpmm(26, 0, 11, 1, 1600000.0, 371.428, 30.0),
    make_cpmm(27, 1, 11, 0, 1400000.0, 910000.0, 30.0),

    make_v3(28, 3, 12, 1, 450000.0, 353.57, 30.0),
    make_cpmm(29, 0, 12, 0, 380000.0, 836000.0, 30.0),

    make_v3(30, 3, 13, 1, 850.0, 637.5, 30.0),
    make_cpmm(31, 0, 13, 3, 600.0, 1260000.0, 30.0),
    make_cpmm(32, 1, 13, 0, 480.0, 1008000.0, 30.0),

    // Cross-alt bridges creating 3/4-hop triangular loops
    make_cpmm(33, 1, 9, 8, 90000.0, 55000.0, 30.0),
    make_cpmm(34, 0, 12, 11, 300000.0, 1015384.0, 30.0),
    make_cpmm(35, 1, 5, 10, 620.0, 12593.75, 30.0),
  ]
  pools
}

pub fn benchmark() -> UInt64 {
  if !verify_kat() {
    return 0xDEAD0001UL
  }

  let num_tokens = 14
  let anchors : Array[Int] = [0, 1, 2, 4]
  // Gas fee (~$20 equiv) expressed in each token's units
  let gas_by_token : Array[Double] = [
    20.0, 20.0 / 2800.0, 20.0, 20.0, 20.0 / 68000.0,
    20.0 / 3250.0, 20.0 / 3100.0, 20.0 / 1.1, 20.0 / 18.0, 20.0 / 11.0,
    20.0 / 160.0, 20.0 / 0.65, 20.0 / 2.2, 20.0 / 2100.0,
  ]

  let pools = build_defi_universe()
  let rng : Ref[UInt64] = { val: 0x4D45565F41524232UL }
  let buf = @buffer.new()
  let mut h = 14695981039346656037UL

  for blk = 0; blk < 16; blk = blk + 1 {
    // Inject deterministic whale order-flow shocks into 6 random pools per block
    for s = 0; s < 6; s = s + 1 {
      let r = splitmix64(rng)
      let p_idx = (r % pools.length().to_uint64()).to_int()
      let p = pools[p_idx]
      let in_c = ((r >> 12) % p.n_coins.to_uint64()).to_int()
      let mut out_c = ((r >> 20) % (p.n_coins - 1).to_uint64()).to_int()
      if out_c >= in_c {
        out_c += 1
      }
      let frac = 0.015 + ((r >> 28) % 55UL).to_double() * 0.0015 // 1.5% .. 9.75% of reserve
      let dx = p.reserves[in_c] * frac
      let prev_k = match p.kind {
        Cpmm => p.reserves[in_c] * p.reserves[out_c]
        _ => 0.0
      }
      ignore(pool_execute_swap(p, in_c, out_c, dx))
      match p.kind {
        Cpmm => {
          let new_k = p.reserves[in_c] * p.reserves[out_c]
          if new_k + 1.0e-6 < prev_k {
            return 0xDEAD0002UL
          }
        }
        _ => ()
      }
    }

    let summary = solve_block_mev(pools, num_tokens, anchors, gas_by_token, buf)
    h = fnv1a_u64(h, summary.spfa_neg_cycles.to_uint64())
    h = fnv1a_u64(h, summary.candidate_cycles.to_uint64())
    h = fnv1a_u64(h, summary.executed_arbs.to_uint64())
    h = fnv1a_u64(h, quant_f64(summary.total_profit, 100.0))
    h = fnv1a_u64(h, quant_f64(summary.total_volume, 100.0))
  }

  let bytes = buf.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = (h ^ bytes[i].to_uint64()) * 1099511628211UL
  }
  h
}
